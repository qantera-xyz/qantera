#!/usr/bin/env node
// Local chain only: deploys MLDSAKeyFactory + QanteraOracle (the ten real asset/feed addresses) to an anvil node started with
// --chain-id 4663, precomputes and registers the PUBLIC TEST key "qantera public test key A", and prints the addresses as JSON.
// Uses anvil's well-known first dev account; refuses any RPC that is not on localhost.
//   node scripts/deploy-anvil.mjs http://127.0.0.1:4941
import { createPublicClient, createWalletClient, http, keccak256, toBytes, toHex } from "viem";
import { privateKeyToAccount } from "viem/accounts";
import { ml_dsa44 } from "@noble/post-quantum/ml-dsa.js";
import { readFileSync } from "node:fs";

const url = process.argv[2] ?? "http://127.0.0.1:4941";
if (!/^http:\/\/(127\.0\.0\.1|localhost):\d+$/.test(url)) throw new Error("local RPC only");
const ANVIL_DEV_KEY = "0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80"; // anvil default account 0 (public)
const chain = { id: 4663, name: "anvil-4663", nativeCurrency: { name: "Ether", symbol: "ETH", decimals: 18 }, rpcUrls: { default: { http: [url] } } };
const account = privateKeyToAccount(ANVIL_DEV_KEY);
const pub = createPublicClient({ chain, transport: http(url) });
const wallet = createWalletClient({ chain, transport: http(url), account });
const art = JSON.parse(readFileSync(new URL("../src/lib/contracts/bytecode.json", import.meta.url)));
const oracleAbi = JSON.parse(readFileSync(new URL("../src/lib/contracts/oracle-abi.json", import.meta.url)));
const factoryAbi = JSON.parse(readFileSync(new URL("../src/lib/contracts/factory-abi.json", import.meta.url)));
const assetsSrc = readFileSync(new URL("../src/config/assets.ts", import.meta.url), "utf8");
const assets = [...assetsSrc.matchAll(/symbol: "([A-Z]+)", name: "[^"]+", token: "(0x[0-9a-fA-F]{40})", feed: "(0x[0-9a-fA-F]{40})"/g)].map((m) => ({
  token: m[2], chainlinkFeed: m[3], symbol: toHex(toBytes(m[1], { size: 32 })),
}));
if (assets.length !== 10) throw new Error("asset list not parsed");

const gas = {};
const wait = async (hash, label) => {
  const r = await pub.waitForTransactionReceipt({ hash });
  if (r.status !== "success") throw new Error(`${label} failed`);
  gas[label] = Number(r.gasUsed);
  return r;
};
const factoryTx = await wallet.deployContract({ abi: factoryAbi, bytecode: art.MLDSAKeyFactory });
const f = await wait(factoryTx, "deploy MLDSAKeyFactory");
const factory = f.contractAddress;
const oracleTx = await wallet.deployContract({ abi: oracleAbi, bytecode: art.QanteraOracle, args: [factory, assets] });
const o = await wait(oracleTx, "deploy QanteraOracle");
const oracle = o.contractAddress;
const { publicKey } = ml_dsa44.keygen(keccak256(toBytes("qantera public test key A"), "bytes"));
const pk = toHex(publicKey);
await wait(await wallet.writeContract({ address: factory, abi: factoryAbi, functionName: "registerA", args: [0, pk], gas: 9_000_000n }), "registerA");
await wait(await wallet.writeContract({ address: factory, abi: factoryAbi, functionName: "registerT", args: [0, pk], gas: 4_000_000n }), "registerT");
await wait(await wallet.writeContract({ address: oracle, abi: oracleAbi, functionName: "registerPublisher", args: [pk] }), "registerPublisher");
console.log(JSON.stringify({ factory, oracle, factoryTx, oracleTx, deployBlock: Number(o.blockNumber), keyHash: keccak256(pk), gas }));
