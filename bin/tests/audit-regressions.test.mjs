import { describe, it } from "node:test";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

const repoRoot = path.resolve(import.meta.dirname, "../..");

function runFailure(cmd, args, opts = {}) {
    try {
        execFileSync(cmd, args, {
            cwd: repoRoot,
            encoding: "utf8",
            stdio: ["ignore", "pipe", "pipe"],
            ...opts,
        });
        assert.fail(`Expected ${cmd} ${args.join(" ")} to fail`);
    } catch (err) {
        return {
            status: err.status,
            stdout: err.stdout || "",
            stderr: err.stderr || "",
        };
    }
}

describe("CLI audit regressions", () => {
    it("bin/new-game refuses reserved target names", () => {
        const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "gnusto-new-game-"));
        try {
            const res = runFailure("bin/new-game", ["Gnusto", path.join(tmp, "Gnusto")]);
            assert.notEqual(res.status, 0);
            assert.match(res.stderr, /reserved/i);
        } finally {
            fs.rmSync(tmp, { recursive: true, force: true });
        }
    });

    it("bin/playtest-routes rejects unknown flags and --force=val", () => {
        const res1 = runFailure("bin/playtest-routes", ["Dungeon", "list", "--bogus"]);
        assert.notEqual(res1.status, 0);
        assert.match(res1.stderr, /unknown flag/i);

        const res2 = runFailure("bin/playtest-routes", ["Dungeon", "list", "--force=yes"]);
        assert.notEqual(res2.status, 0);
        assert.match(res2.stderr, /does not take a value/i);
    });

    it("bin/playtest-preflight rejects single-dash unknown flags and --all --headless", () => {
        const res1 = runFailure("bin/playtest-preflight", ["-z"]);
        assert.notEqual(res1.status, 0);
        assert.match(res1.stderr, /unknown flag/i);

        const res2 = runFailure("bin/playtest-preflight", ["--all", "--headless"]);
        assert.notEqual(res2.status, 0);
        assert.match(res2.stderr, /--all/i);
    });
});
