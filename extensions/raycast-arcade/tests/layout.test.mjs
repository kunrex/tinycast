import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import test from "node:test";
import { fitAsciiBoard } from "../src/game-layout.mjs";

const source = (game) => readFileSync(new URL(`../src/${game}.jsx`, import.meta.url), "utf8");

function checkFrame(markdown, maxWidth = 425, appearance = "dark") {
  const fitted = fitAsciiBoard(markdown, appearance, maxWidth);
  const match = fitted.match(/!\[\]\(data:image\/svg\+xml,([^\s]+)\)/);
  assert.ok(match, "ASCII board becomes a standalone image");
  const svg = decodeURIComponent(match[1]);
  const [, width, height] = svg.match(/width="([\d.]+)" height="([\d.]+)"/);
  assert.ok(Number(width) <= maxWidth);
  assert.ok(Number(height) <= 350);
  const rows = markdown
    .match(/```\n?([\s\S]*?)```/)[1]
    .replace(/\n$/, "")
    .split("\n");
  const expected = rows.flatMap((row, line) =>
    Array.from(row, (character, column) => ({
      x: [4 + column * 8],
      y: line * 16 + 17,
      text: character,
    })).filter(({ text }) => text !== " ")
  );
  const actual = Array.from(svg.matchAll(/<text x="([^"]+)" y="([^"]+)">([^<]*)<\/text>/g), (match) => ({
    x: match[1].split(" ").map(Number),
    y: Number(match[2]),
    text: match[3].replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&amp;/g, "&"),
  }));
  assert.deepEqual(actual, expected, "every visible character stays on its original 8 by 16 pt grid");
  assert.ok(svg.includes(`fill="${appearance === "light" ? "#000000" : "#FFFFFF"}"`));
  return svg;
}

test("Tetris's actual board generator fits both text sizes, including next piece and score", () => {
  const generator = source("tetris").split("let generateMarkdown = () => {")[1].split("\n  };\n")[0];
  for (const textSize of ["medium", "large"]) {
    const board = new Function(
      "environment",
      "game",
      "bag",
      "level",
      "lines",
      "points",
      "startTime",
      "convertToMmSs",
      generator
    )(
      { textSize },
      Array.from({ length: 22 }, () => Array(10).fill(1)),
      {
        current: [
          [
            [1, 1, 1, 1],
            [0, 0, 0, 0],
            [0, 0, 0, 0],
            [0, 0, 0, 0],
          ],
        ],
      },
      15,
      999999,
      999999,
      0,
      () => "99:59"
    );
    const svg = checkFrame(`\`\`\`${board}\`\`\``);
    const text = Array.from(svg.matchAll(/<text[^>]*>([^<]*)<\/text>/g), (match) => match[1]).join("");
    assert.ok(text.includes("POINTS:999999"));
    assert.ok(text.includes("NEXT:"));
  }
});

test("Snake's actual start and game-over screens fit in the split pane", () => {
  for (const smallText of [true, false]) {
    for (const name of ["gameStart", "gameOver"]) {
      const template = source("snake").split(`let ${name} = `)[1].split(";\n")[0];
      const markdown = new Function("smallText", "score", `return ${template}`)(smallText, 999999);
      checkFrame(markdown);
    }
    const rows = smallText ? 18 : 15;
    const cols = smallText ? 30 : 26;
    checkFrame(
      `\`\`\`\n${Array(rows + 2)
        .fill("│" + "░▒".repeat(cols) + "│")
        .join("\n")}\n\`\`\``
    );
  }
});

test("Dino's full boards fit without changing the playfield dimensions", () => {
  assert.ok(source("dino").includes('boardWidth = environment.textSize === "medium" ? 106 : 92'));
  for (const [cols, rows] of [
    [106, 20],
    [92, 17],
  ]) {
    for (const appearance of ["light", "dark"]) {
      checkFrame(`\`\`\`${Array(rows).fill("█".repeat(cols)).join("\n")}\n\`\`\``, 725, appearance);
    }
  }
});

test("ASCII escaping preserves whitespace and markdown URL delimiters", () => {
  const svg = checkFrame("```\n  <&> (score)  \n```", 425, "light");
  assert.ok(svg.includes('xml:space="preserve"'));
  assert.ok(svg.includes('<text x="20" y="17">&lt;</text>'));
  assert.ok(svg.includes('<text x="28" y="17">&amp;</text>'));
  assert.ok(svg.includes('<text x="36" y="17">&gt;</text>'));
  assert.ok(svg.includes('<text x="52" y="17">(</text>'));
  const fitted = fitAsciiBoard("```\n  <&> (score)  \n```", "light");
  assert.ok(fitted.includes("%28"));
  assert.ok(fitted.includes("%29"));
  assert.ok(svg.includes('viewBox="0 0 128 24"'));
  assert.equal(fitAsciiBoard("# Game Paused\nPress enter.", "dark"), "# Game Paused\nPress enter.");
});

test(
  "AppKit rasterizes leading and internal ASCII spaces on the exact grid",
  { skip: process.platform !== "darwin" },
  () => {
    const rows = ["XX", "  XX", "X   X", "", "     ", "   X X  ", "██  ██"];
    const fixtures = ["light", "dark"].map((appearance) => {
      const actual = checkFrame(`\`\`\`\n${rows.join("\n")}\n\`\`\``, 425, appearance);
      // Independent reference uses translated single-glyph origins instead of text x/y positioning.
      const glyphs = rows.flatMap((row, line) =>
        Array.from(row, (glyph, column) =>
          glyph === " "
            ? ""
            : `<g transform="translate(${4 + column * 8}, ${17 + line * 16})"><text>${glyph}</text></g>`
        )
      );
      const expected = actual.replace(/<text[\s\S]*<\/text>/, glyphs.join(""));
      return { actual, expected };
    });
    const result = spawnSync("swift", [fileURLToPath(new URL("./appkit-svg.swift", import.meta.url))], {
      input: JSON.stringify(fixtures),
      encoding: "utf8",
      timeout: 120000,
    });
    assert.ifError(result.error);
    assert.equal(result.status, 0, result.stdout + result.stderr);
  }
);

test("Wordle's six rows fit the split pane without changing their coordinate canvas", () => {
  const [, width, height] = source("wordle").match(/<svg width="(\d+)" height="(\d+)" viewBox=/);
  assert.equal(Number(width), 260);
  assert.equal(Number(height), 50);
  assert.ok(Number(width) <= 427);
  assert.ok(Number(height) * 6 + 5 * 6 <= 361);
});

test("2048 retains its complete original canvas within a bounded SVG frame", () => {
  const [, width, height, viewBox] = source("game2048").match(
    /<svg[^>]*width="(\d+)" height="(\d+)" viewBox="([^"]+)"/
  );
  assert.equal(viewBox, "0 0 2250 1000");
  assert.ok(Number(width) <= 730);
  assert.ok(Number(height) <= 350);
  assert.equal(Number(width) / Number(height), 2250 / 1000);
});
