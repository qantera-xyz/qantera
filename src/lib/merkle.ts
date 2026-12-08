import { concat, encodeAbiParameters, keccak256, type Hex } from "viem";

/*
 * The round tree, identical to contracts/src/QanteraMerkle.sol: leaf = keccak256(abi.encode(asset, price, ts)) with entries
 * strictly ascending by asset address; parent = keccak256(min(a, b) ‖ max(a, b)); an odd node at the end of a level is
 * carried up unchanged. Used by the publisher (to build rounds) and the browser (to check them).
 */

export type Entry = { asset: Hex; price: bigint; ts: bigint };

export const leafOf = (e: Entry): Hex =>
  keccak256(encodeAbiParameters([{ type: "address" }, { type: "uint64" }, { type: "uint64" }], [e.asset, e.price, e.ts]));

export function parentOf(a: Hex, b: Hex): Hex {
  return BigInt(a) < BigInt(b) ? keccak256(concat([a, b])) : keccak256(concat([b, a]));
}

const ZERO = `0x${"0".repeat(64)}` as Hex;

/** Sorts entries by asset address (the order the contract requires). */
export const sortEntries = (list: Entry[]) => [...list].sort((x, y) => (BigInt(x.asset) < BigInt(y.asset) ? -1 : BigInt(x.asset) > BigInt(y.asset) ? 1 : 0));

export function rootOf(leaves: Hex[]): Hex {
  if (leaves.length === 0) return ZERO;
  let level = [...leaves];
  while (level.length > 1) {
    const next: Hex[] = [];
    for (let i = 0; i < level.length; i += 2) next.push(i + 1 < level.length ? parentOf(level[i], level[i + 1]) : level[i]);
    level = next;
  }
  return level[0];
}

export function proofOf(leaves: Hex[], index: number): Hex[] {
  if (index < 0 || index >= leaves.length) throw new Error("Leaf index out of range.");
  const proof: Hex[] = [];
  let level = [...leaves];
  let i = index;
  while (level.length > 1) {
    const sib = i ^ 1;
    if (sib < level.length) proof.push(level[sib]);
    const next: Hex[] = [];
    for (let k = 0; k < level.length; k += 2) next.push(k + 1 < level.length ? parentOf(level[k], level[k + 1]) : level[k]);
    level = next;
    i >>= 1;
  }
  return proof;
}

export function verifyProof(proof: Hex[], root: Hex, leaf: Hex): boolean {
  if (root === ZERO) return false;
  let node = leaf;
  for (const p of proof) node = parentOf(node, p);
  return node.toLowerCase() === root.toLowerCase();
}
