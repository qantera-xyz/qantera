import { test } from "node:test";
import assert from "node:assert/strict";
import { leafOf, proofOf, rootOf, sortEntries, verifyProof, type Entry } from "./merkle.ts";
import { price8, roundDigest, toPrice8 } from "./round.ts";

const e = (a: string, p: bigint, t: bigint): Entry => ({ asset: `0x${a.padStart(40, "0")}` as `0x${string}`, price: p, ts: t });

test("shared vector matches the Solidity tree (contracts/test/QanteraMerkle.t.sol test_sharedVector)", () => {
  const leaves = [e("1000", 36611500000n, 1800000000n), e("1001", 13097000000n, 1800000000n), e("1002", 34645000000n, 1800000000n)].map(leafOf);
  assert.equal(rootOf(leaves), "0x9a96a553a76c5e585fd83faf84263892d2aa619053e42ab247882a147bf74ffe");
});

test("every leaf proves, a changed price does not, for 1..16 leaves", () => {
  for (let n = 1; n <= 16; n++) {
    const list = Array.from({ length: n }, (_, i) => e((0x1000 + i).toString(16), BigInt(100 + i) * 100_000_000n, 1800000000n));
    const leaves = list.map(leafOf);
    const root = rootOf(leaves);
    for (let i = 0; i < n; i++) {
      assert.ok(verifyProof(proofOf(leaves, i), root, leaves[i]));
      assert.ok(!verifyProof(proofOf(leaves, i), root, leafOf({ ...list[i], price: list[i].price + 1n })));
    }
  }
});

test("empty round root is zero and never verifies", () => {
  assert.equal(rootOf([]), `0x${"0".repeat(64)}`);
  assert.ok(!verifyProof([], `0x${"0".repeat(64)}`, `0x${"0".repeat(64)}`));
});

test("sortEntries orders by address value, not by string case", () => {
  const s = sortEntries([e("B0", 1n, 1n), e("0a", 1n, 1n), e("b1", 1n, 1n)]);
  assert.deepEqual(s.map((x) => x.asset.slice(-2)), ["0a", "B0", "b1"]);
});

test("price conversions are exact", () => {
  assert.equal(toPrice8("$366.7226"), 36672260000n);
  assert.equal(toPrice8("1,234.5"), 123450000000n);
  assert.equal(toPrice8("0.123456789"), 12345679n);
  assert.equal(price8(36611500000n), "366.115");
  assert.equal(price8(100000000n), "1");
  assert.throws(() => toPrice8("abc"));
});

test("round digest is deterministic and binds every field", () => {
  const o = "0x00000000000000000000000000000000000000aa" as const;
  const r = `0x${"11".repeat(32)}` as const;
  const d = roundDigest(4663, o, 1n, r, 100n, 0);
  assert.equal(d, roundDigest(4663, o, 1n, r, 100n, 0));
  assert.notEqual(d, roundDigest(1, o, 1n, r, 100n, 0));
  assert.notEqual(d, roundDigest(4663, o, 2n, r, 100n, 0));
  assert.notEqual(d, roundDigest(4663, o, 1n, r, 101n, 0));
  assert.notEqual(d, roundDigest(4663, o, 1n, r, 100n, 1));
});
