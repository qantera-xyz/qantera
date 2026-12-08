#!/usr/bin/env node
// Checks a QanteraOracle deployment against this repository, using only the chain:
//   node scripts/verify-deployment.mjs --oracle 0x… --oracle-tx 0x… [--factory-tx 0x…]
// 1. chain id is 4663; 2. the oracle's creation transaction carries this repo's compiled QanteraOracle bytecode, followed by
// constructor arguments that decode to (factory, the ten assets of src/config/assets.ts), and created exactly that address;
// 3. KEY_FACTORY() is that factory, it has code, and (with --factory-tx) its creation carried the compiled MLDSAKeyFactory;
// 4. the asset list read from the contract equals the config; 5. a publisher key is registered and precomputed in the factory.
// RPC: VERIFY_RPC_URL if set (any URL), otherwise the official Robinhood Chain RPC resolved over DNS-over-HTTPS.
// Exit code 0 only when every check passes.
import { readFileSync } from "node:fs";
import { decodeAbiParameters, decodeFunctionResult, encodeFunctionData, getAddress, hexToString } from "viem";
import { rpc as rhRpc } from "./rhrpc.mjs";

const args = Object.fromEntries(process.argv.slice(2).reduce((acc, v, i, all) => (v.startsWith("--") ? [...acc, [v.slice(2), all[i + 1]]] : acc), []));
const URL_ = process.env.VERIFY_RPC_URL;
const rpc = URL_
  ? async (method, params = []) => {
      const r = await fetch(URL_, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ jsonrpc: "2.0", id: 1, method, params }) }).then((x) => x.json());
      if (r.error) throw new Error(r.error.message);
      return r.result;
    }
  : rhRpc;
const art = JSON.parse(readFileSync(new URL("../src/lib/contracts/bytecode.json", import.meta.url)));
const oracleAbi = JSON.parse(readFileSync(new URL("../src/lib/contracts/oracle-abi.json", import.meta.url)));
const factoryAbi = JSON.parse(readFileSync(new URL("../src/lib/contracts/factory-abi.json", import.meta.url)));
const assetsSrc = readFileSync(new URL("../src/config/assets.ts", import.meta.url), "utf8");
const assets = [...assetsSrc.matchAll(/symbol: "([A-Z]+)", name: "[^"]+", token: "(0x[0-9a-fA-F]{40})", feed: "(0x[0-9a-fA-F]{40})"/g)].map((m) => ({ symbol: m[1], token: getAddress(m[2]), feed: getAddress(m[3]) }));

let failed = 0;
const check = (label, ok, detail = "") => {
  if (!ok) failed++;
  console.log(`${ok ? "PASS" : "FAIL"}  ${label}${detail ? ` — ${detail}` : ""}`);
};
const read = async (to, abi, functionName, a = []) => decodeFunctionResult({ abi, functionName, data: await rpc("eth_call", [{ to, data: encodeFunctionData({ abi, functionName, args: a }) }, "latest"]) });

const oracle = args.oracle && getAddress(args.oracle);
if (!oracle || !args["oracle-tx"]) {
  console.log("usage: verify-deployment.mjs --oracle 0x… --oracle-tx 0x… [--factory-tx 0x…]");
  process.exit(2);
}
const chainId = Number(BigInt(await rpc("eth_chainId")));
check("chain id 4663 (Robinhood Chain)", chainId === 4663, `got ${chainId}`);
check("oracle has code", ((await rpc("eth_getCode", [oracle, "latest"])) ?? "0x").length > 2);

const tx = await rpc("eth_getTransactionByHash", [args["oracle-tx"]]);
const rc = await rpc("eth_getTransactionReceipt", [args["oracle-tx"]]);
check("creation tx created this oracle", !!rc && rc.status === "0x1" && rc.contractAddress && getAddress(rc.contractAddress) === oracle, rc?.contractAddress ?? "no receipt");
const code = art.QanteraOracle.toLowerCase();
const input = (tx?.input ?? "").toLowerCase();
check("creation bytecode equals this repo's QanteraOracle", input.startsWith(code), `${(code.length - 2) / 2} bytes compiled`);
let factory = null;
if (input.startsWith(code)) {
  const [f, list] = decodeAbiParameters(
    [{ type: "address" }, { type: "tuple[]", components: [{ name: "token", type: "address" }, { name: "chainlinkFeed", type: "address" }, { name: "symbol", type: "bytes32" }] }],
    `0x${input.slice(code.length)}`,
  );
  factory = getAddress(f);
  const same = list.length === assets.length && list.every((a, i) => getAddress(a.token) === assets[i].token && getAddress(a.chainlinkFeed) === assets[i].feed && hexToString(a.symbol, { size: 32 }) === assets[i].symbol);
  check("constructor assets equal src/config/assets.ts", same, `${list.length} assets`);
}
const kf = getAddress(await read(oracle, oracleAbi, "KEY_FACTORY"));
check("KEY_FACTORY matches the constructor argument", factory !== null && kf === factory, kf);
check("key factory has code", ((await rpc("eth_getCode", [kf, "latest"])) ?? "0x").length > 2);
if (args["factory-tx"]) {
  const ft = await rpc("eth_getTransactionByHash", [args["factory-tx"]]);
  const fr = await rpc("eth_getTransactionReceipt", [args["factory-tx"]]);
  check("factory creation bytecode equals the pinned MLDSAKeyFactory", (ft?.input ?? "").toLowerCase() === art.MLDSAKeyFactory.toLowerCase() && fr && getAddress(fr.contractAddress) === kf);
}
const n = Number(await read(oracle, oracleAbi, "assetCount"));
const onchain = await read(oracle, oracleAbi, "assets");
check("asset list read from the contract equals the config", n === assets.length && onchain.length === n && onchain.every((a, i) => getAddress(a.token) === assets[i].token && getAddress(a.chainlinkFeed) === assets[i].feed), `${n} assets`);
const keyHash = await read(oracle, oracleAbi, "publisherKeyHash");
const registered = keyHash !== `0x${"0".repeat(64)}`;
check("publisher key registered", registered, keyHash);
if (registered) check("publisher key precomputed in the factory", await read(kf, factoryAbi, "isRegistered", [0, keyHash]));
console.log(failed ? `\n${failed} check(s) failed` : "\nall checks passed");
process.exit(failed ? 1 : 0);
