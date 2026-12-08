import { encodeAbiParameters, keccak256, toBytes, type Hex } from "viem";

/* What the publisher key signs, identical to QanteraOracle.roundDigest / rotateDigest / cancelDigest. */

export const ROUND_TYPEHASH = keccak256(toBytes("QanteraRound(uint256 chainId,address oracle,uint64 roundId,bytes32 root,uint64 validUntil,uint8 flags)"));
export const ROTATE_TYPEHASH = keccak256(toBytes("QanteraRotate(uint256 chainId,address oracle,bytes32 currentKeyHash,bytes32 newKeyHash,uint64 nonce)"));
export const CANCEL_TYPEHASH = keccak256(toBytes("QanteraCancel(uint256 chainId,address oracle,bytes32 currentKeyHash,bytes32 newKeyHash,uint64 nonce)"));

export const FLAG_MARKET_CLOSED = 1;

export function roundDigest(chainId: number, oracle: Hex, roundId: bigint, root: Hex, validUntil: bigint, flags: number): Hex {
  return keccak256(
    encodeAbiParameters(
      [{ type: "bytes32" }, { type: "uint256" }, { type: "address" }, { type: "uint64" }, { type: "bytes32" }, { type: "uint64" }, { type: "uint8" }],
      [ROUND_TYPEHASH, BigInt(chainId), oracle, roundId, root, validUntil, flags],
    ),
  );
}

function keyDigest(typehash: Hex, chainId: number, oracle: Hex, current: Hex, next: Hex, nonce: bigint): Hex {
  return keccak256(
    encodeAbiParameters(
      [{ type: "bytes32" }, { type: "uint256" }, { type: "address" }, { type: "bytes32" }, { type: "bytes32" }, { type: "uint64" }],
      [typehash, BigInt(chainId), oracle, current, next, nonce],
    ),
  );
}

export const rotateDigest = (chainId: number, oracle: Hex, current: Hex, next: Hex, nonce: bigint) => keyDigest(ROTATE_TYPEHASH, chainId, oracle, current, next, nonce);
export const cancelDigest = (chainId: number, oracle: Hex, current: Hex, next: Hex, nonce: bigint) => keyDigest(CANCEL_TYPEHASH, chainId, oracle, current, next, nonce);

/** Price with 8 decimals as a plain decimal string, e.g. 36611500000n -> "366.115". */
export function price8(p: bigint): string {
  const whole = p / 100_000_000n;
  const frac = (p % 100_000_000n).toString().padStart(8, "0").replace(/0+$/, "");
  return frac ? `${whole}.${frac}` : whole.toString();
}

/** Decimal string to 8-decimal integer, exact (no float), rounding half up past 8 decimals. */
export function toPrice8(s: string): bigint {
  const m = /^\s*\$?([0-9][0-9,]*)(?:\.([0-9]+))?\s*$/.exec(s);
  if (!m) throw new Error(`Not a price: ${s}`);
  const whole = BigInt(m[1].replace(/,/g, ""));
  const fracRaw = m[2] ?? "";
  let frac = BigInt((fracRaw + "00000000").slice(0, 8));
  if (fracRaw.length > 8 && Number(fracRaw[8]) >= 5) frac += 1n;
  return whole * 100_000_000n + frac;
}
