#!/usr/bin/env node
// Copies ABIs and creation bytecode from the forge build (contracts/out) into src/lib/contracts/ for the site, the
// publisher, the local deploy script and verify-deployment. Run after `forge build` in contracts/.
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const out = join(root, "contracts", "out");
const pick = (file, name) => {
  const j = JSON.parse(readFileSync(join(out, file, `${name}.json`), "utf8"));
  return { abi: j.abi, bytecode: j.bytecode.object };
};
const oracle = pick("QanteraOracle.sol", "QanteraOracle");
const factory = pick("MLDSAKeyFactory.sol", "MLDSAKeyFactory");
mkdirSync(join(root, "src", "lib", "contracts"), { recursive: true });
writeFileSync(join(root, "src", "lib", "contracts", "oracle-abi.json"), JSON.stringify(oracle.abi) + "\n");
writeFileSync(join(root, "src", "lib", "contracts", "factory-abi.json"), JSON.stringify(factory.abi) + "\n");
writeFileSync(join(root, "src", "lib", "contracts", "bytecode.json"), JSON.stringify({ QanteraOracle: oracle.bytecode, MLDSAKeyFactory: factory.bytecode }) + "\n");
console.log(`oracle ${oracle.bytecode.length / 2 - 1} B, factory ${factory.bytecode.length / 2 - 1} B`);
