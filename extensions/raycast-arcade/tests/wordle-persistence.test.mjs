import assert from "node:assert/strict";
import fs from "node:fs";
import test from "node:test";
import vm from "node:vm";

// Exercise the actual component's callbacks without React, Raycast, or a JSX compiler.
// Only imports and the presentation return are replaced; game/persistence code is unchanged.
const source =
  fs
    .readFileSync(new URL("../src/wordle.jsx", import.meta.url), "utf8")
    .replace(/^import [\s\S]*? from "[^"]+";\n/gm, "")
    .replace("export default function Wordle()", "function Wordle()")
    .split("  return (\n    <List")[0] +
  `  return { submit, replay, setSelectedTab, setGuess, unlimitedBoard,
    unlimitedTarget, unlimitedGuessCount, unlimitedHasGuessed, stats };
  }`;

const blankBoard = () =>
  Array.from({ length: 6 }, () => Array.from({ length: 5 }, () => ({ letter: "", color: "#787C7E" })));
const plain = (value) => JSON.parse(JSON.stringify(value));
const today = () => new Date().toISOString().split("T")[0];

function launch(entries = {}) {
  const storage = new Map(Object.entries(entries));
  const hooks = [];
  let cursor = 0;
  let fetchOptions;
  let random = 0;
  function useState(initial) {
    const index = cursor++;
    if (!(index in hooks)) hooks[index] = initial;
    return [
      hooks[index],
      (next) => {
        hooks[index] = typeof next === "function" ? next(hooks[index]) : next;
      },
    ];
  }
  const context = vm.createContext({
    useState,
    useRef: (initial) => useState({ current: initial })[0],
    useFetch: (_url, options) => {
      fetchOptions = options;
    },
    LocalStorage: {
      getItem: async (key) => storage.get(key),
      setItem: async (key, value) => {
        storage.set(key, value);
      },
    },
    allowedList: ["cigar", "rebut"],
    wordlist: ["cigar", "rebut"],
    Math: Object.assign(Object.create(Math), { random: () => random }),
    structuredClone,
    setInterval: () => undefined,
    showToast: () => undefined,
    Toast: { Style: {} },
  });
  vm.runInContext(source, context);
  const render = () => {
    cursor = 0;
    return context.Wordle();
  };
  render();
  return {
    storage,
    render,
    random: (value) => {
      random = value;
    },
    load: async () => {
      await fetchOptions.onData({ days_since_launch: 123, solution: "rebut" });
      await new Promise(setImmediate);
      return render();
    },
  };
}

function savedGame(guessCount = 1, hasGuessed = false) {
  const board = blankBoard();
  for (let i = 0; i < guessCount; i++) {
    board[i] = [..."REBUT"].map((letter) => ({ letter, color: "#787C7E" }));
  }
  return { target: "rebut", board, guessCount, hasGuessed };
}

for (const scenario of [
  { name: "across a Daily date rollover", daily: { wordleDate: "2000-01-01" } },
  { name: "without Daily guard keys", daily: { wordleDate: today() } },
  {
    name: "before Daily's completed-game early return",
    daily: {
      wordleDate: today(),
      wordleBoard: JSON.stringify(blankBoard()),
      wordleGuessCount: "2",
      wordleHasGuessed: "true",
    },
  },
]) {
  test(`restores Unlimited target and progress ${scenario.name}`, async () => {
    const saved = savedGame();
    const app = launch({ ...scenario.daily, wordleUnlimitedState: JSON.stringify(saved) });
    const game = await app.load();
    assert.equal(game.unlimitedTarget.current, saved.target);
    assert.equal(game.unlimitedGuessCount.current, saved.guessCount);
    assert.equal(game.unlimitedHasGuessed.current, saved.hasGuessed);
    assert.deepEqual(plain(game.unlimitedBoard), saved.board);
  });
}

test("legacy progress without a target resets only Unlimited, preserving Daily and stats", async () => {
  const original = {
    wordleDate: today(),
    wordleBoard: JSON.stringify(blankBoard()),
    wordleGuessCount: "0",
    wordleHasGuessed: "false",
    wordleUnlimitedBoard: JSON.stringify(savedGame().board),
    wordleUnlimitedGuessCount: "1",
    wordleUnlimitedHasGuessed: "false",
    wordleStats: JSON.stringify({ daily: { played: 7 }, unlimited: { played: 9 } }),
  };
  const app = launch(original);
  const game = await app.load();
  assert.equal(game.unlimitedGuessCount.current, 0);
  assert.equal(game.unlimitedHasGuessed.current, false);
  assert.deepEqual(plain(game.unlimitedBoard), blankBoard());
  const saved = JSON.parse(app.storage.get("wordleUnlimitedState"));
  assert.equal(saved.target, game.unlimitedTarget.current);
  assert.deepEqual(saved.board, blankBoard());
  for (const key of ["wordleDate", "wordleBoard", "wordleGuessCount", "wordleHasGuessed", "wordleStats"]) {
    assert.equal(app.storage.get(key), original[key], key);
  }
  assert.deepEqual(plain(game.stats), JSON.parse(original.wordleStats));
});

test("stats still restore when Daily rolls over", async () => {
  const stats = { daily: { played: 7 }, unlimited: { played: 9 } };
  const app = launch({ wordleDate: "2000-01-01", wordleStats: JSON.stringify(stats) });
  assert.deepEqual(plain((await app.load()).stats), stats);
  assert.equal(app.storage.get("wordleStats"), JSON.stringify(stats));
});

for (const scenario of [
  { name: "in-progress guess", count: 0, guess: "rebut", won: false },
  { name: "winning guess", count: 0, guess: "cigar", won: true },
  { name: "sixth losing guess", count: 5, guess: "rebut", won: false },
]) {
  test(`persists a coherent snapshot after ${scenario.name}`, async () => {
    const saved = { ...savedGame(scenario.count), target: "cigar" };
    const app = launch({ wordleUnlimitedState: JSON.stringify(saved) });
    let game = await app.load();
    game.setSelectedTab("unlimited");
    game.setGuess(scenario.guess);
    game = app.render();
    game.submit();
    await new Promise(setImmediate);
    const snapshot = JSON.parse(app.storage.get("wordleUnlimitedState"));
    assert.equal(snapshot.target, "cigar");
    assert.equal(snapshot.guessCount, scenario.count + 1);
    assert.equal(snapshot.hasGuessed, scenario.won);
    assert.equal(snapshot.board[scenario.count].map((cell) => cell.letter).join(""), scenario.guess.toUpperCase());
    const restored = await launch(Object.fromEntries(app.storage)).load();
    assert.deepEqual(plain(restored.unlimitedBoard), snapshot.board);
    assert.equal(restored.unlimitedTarget.current, snapshot.target);
    assert.equal(restored.unlimitedGuessCount.current, snapshot.guessCount);
    assert.equal(restored.unlimitedHasGuessed.current, snapshot.hasGuessed);
  });
}

test("Replay persists its new target and empty board before any guesses", async () => {
  const app = launch({ wordleUnlimitedState: JSON.stringify({ ...savedGame(2, true), target: "cigar" }) });
  const game = await app.load();
  app.random(0.99);
  game.replay();
  await new Promise(setImmediate);
  const snapshot = JSON.parse(app.storage.get("wordleUnlimitedState"));
  assert.deepEqual(snapshot, { target: "rebut", board: blankBoard(), guessCount: 0, hasGuessed: false });
  const restored = await launch(Object.fromEntries(app.storage)).load();
  assert.equal(restored.unlimitedTarget.current, "rebut");
  assert.equal(restored.unlimitedGuessCount.current, 0);
  assert.equal(restored.unlimitedHasGuessed.current, false);
  assert.deepEqual(plain(restored.unlimitedBoard), blankBoard());
});
