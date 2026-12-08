#!/usr/bin/env node
// Helper for forge tests (vm.ffi): ML-DSA-44 key generation and signing with @noble/post-quantum.
// Test keys only: the seed is passed on the command line, so never use it for a real publisher key.
//   node scripts/mldsa-sign.mjs pk   <seed32hex>            -> 0x<public key>
//   node scripts/mldsa-sign.mjs sign <seed32hex> <msgHex>   -> 0x<signature> (pure ML-DSA, empty context)
import { ml_dsa44 } from "@noble/post-quantum/ml-dsa.js";

const hex = (u8) => "0x" + Buffer.from(u8).toString("hex");
const bytes = (h) => new Uint8Array(Buffer.from(h.replace(/^0x/, ""), "hex"));

const [mode, seedHex, msgHex] = process.argv.slice(2);
const seed = bytes(seedHex ?? "");
if (seed.length !== 32) {
  console.error("seed must be 32 bytes of hex");
  process.exit(2);
}
const { publicKey, secretKey } = ml_dsa44.keygen(seed);
if (mode === "pk") {
  process.stdout.write(hex(publicKey));
} else if (mode === "sign") {
  process.stdout.write(hex(ml_dsa44.sign(bytes(msgHex ?? ""), secretKey)));
} else {
  console.error("mode must be pk or sign");
  process.exit(2);
}
