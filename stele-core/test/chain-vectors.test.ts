// The server half of the shared v2 vectors. src/lib/__tests__/chain-vectors.test.ts
// checks the browser encoder against the same file. The two chains never
// exchange hashes, so nothing at runtime would notice if their encodings
// diverged; this is what does. Expected values come from an independent encoder.

import { describe, it } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { CHAIN_VERSION, chainHash, chainInput, type ChainableEvent } from "../src/chain.js";

type Vector = {
  name: string;
  prevHash: string;
  sessionId: string;
  timestamp: string;
  event: ChainableEvent;
  preimage: string;
  sha256: string;
};

const file = JSON.parse(
  readFileSync(new URL("../../test-vectors/chain-v2.json", import.meta.url), "utf8")
) as { chainVersion: string; vectors: Vector[] };

describe("server chain encoder matches the shared v2 vectors", () => {
  it("fixture version is the version the server writes", () => {
    assert.equal(file.chainVersion, CHAIN_VERSION);
    assert.ok(file.vectors.length > 0);
  });

  for (const v of file.vectors) {
    it(v.name, () => {
      assert.equal(chainInput(v.prevHash, v.event, v.sessionId, v.timestamp), v.preimage);
      assert.equal(chainHash(v.prevHash, v.event, v.sessionId, v.timestamp), v.sha256);
    });
  }
});
