import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { pathToFileURL } from "node:url";
import test from "node:test";

// Run against a separately built bundle and Tinycast's shipped-runtime harness:
// ARCADE_BUILD_DIR=/tmp/arcade-build TINYCAST_HARNESS=/path/to/tinycast/Scripts/raycast-runtime/test.mjs \
//   node --test tests/tetris-runtime.test.mjs
const { ARCADE_BUILD_DIR, TINYCAST_HARNESS } = process.env;
const skip = !ARCADE_BUILD_DIR || !TINYCAST_HARNESS ? "set ARCADE_BUILD_DIR and TINYCAST_HARNESS" : false;
const wait = () => new Promise((resolve) => setTimeout(resolve, 80));

for (const textSize of ["medium", "large"]) {
  for (const appearance of ["light", "dark", undefined]) {
    test(`built Tetris renders and accepts input: ${textSize}, ${appearance}`, { skip }, async () => {
      const { createHarness, bootConfig } = await import(pathToFileURL(TINYCAST_HARNESS).href);
      const harness = createHarness();
      const config = bootConfig();
      config.environment = { ...config.environment, textSize, appearance };
      harness.boot(config);
      const filename = join(ARCADE_BUILD_DIR, "tetris.js");
      try {
        harness.start("tetris", readFileSync(filename, "utf8"), filename, ARCADE_BUILD_DIR, "view", {});
        await wait();
        assert.deepEqual(harness.state.failures, [], "JSX must resolve without host-global _jsx");
        const list = () => harness.state.trees.at(-1).children[0].children[0];
        const markdown = () => list().children[0].props.detail.props.markdown;
        const svg = () => decodeURIComponent(markdown().match(/^!\[\]\(data:image\/svg\+xml,(.*)\)$/)[1]);
        assert.ok(svg().includes(`fill="${appearance === "light" ? "#000000" : "#FFFFFF"}"`));
        assert.ok(svg().includes("<text "), "effects must generate the actual board, not just an empty first render");
        for (const key of ["a", "d", "w", "s", " "]) {
          harness.dispatch("tetris", list().props.onSearchTextChange.$fn, [key]);
          await wait();
          assert.deepEqual(harness.state.failures, []);
          assert.ok(svg().includes("<text "));
        }
        harness.dispatch("tetris", list().props.onSelectionChange.$fn, ["help"]);
        await wait();
        assert.equal(list().props.selectedItemId, "help");
        harness.dispatch("tetris", list().props.onSelectionChange.$fn, ["game"]);
        await wait();
        assert.equal(list().props.selectedItemId, "game");
        assert.deepEqual(harness.state.failures, []);
      } finally {
        harness.stop("tetris");
      }
    });
  }
}
