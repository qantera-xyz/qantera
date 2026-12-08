// Reads every address the product uses from the chain and prints a report of what it found.
// Run: node scripts/check-onchain.mjs
import { decodeAbiParameters, encodeFunctionData, keccak256, parseAbi } from "viem";
import { rpc, call } from "./rhrpc.mjs";

const ASSETS = [
  ["TSLA", "0x322f0929c4625ed5bad873c95208d54e1c003b2d", "0x4A1166a659A55625345e9515b32adECea5547C38"],
  ["NVDA", "0xd0601ce157db5bdc3162bbac2a2c8af5320d9eec", "0x379EC4f7C378F34a1B47E4F3cbeBCbAC3E8E9F15"],
  ["AAPL", "0xaf3d76f1834a1d425780943c99ea8a608f8a93f9", "0x6B22A786bAa607d76728168703a39Ea9C99f2cD0"],
  ["META", "0xc0d6457c16cc70d6790dd43521c899c87ce02f35", "0x7C38C00C30BEe9378381E7B6135d7283356D71b1"],
  ["GOOGL", "0x2e0847e8910a9732eb3fb1bb4b70a580adad4fe3", "0xF6f373a037c30F0e5010d854385cA89185AE638b"],
  ["AMZN", "0x12f190a9f9d7d37a250758b26824b97ce941bf54", "0xD5a1508ceD74c084eBf3cBe853e2C968fB2a651C"],
  ["MSFT", "0xe93237c50d904957cf27e7b1133b510c669c2e74", "0x45C3C877C15E6BA2EBB19eA114Ea508d14C1Af2E"],
  ["SPY", "0x117cc2133c37b721f49de2a7a74833232b3b4c0c", "0x319724394D3A0e3669269846abE664Cd621f9f6A"],
  ["QQQ", "0xd5f3879160bc7c32ebb4dc785f8a4f505888de68", "0x80901d846d5D7B030F26B480776EE3b29374C2ae"],
  ["COIN", "0x6330d8c3178a418788df01a47479c0ce7ccf450b", "0xA3a468A452940B7D6b69991207B508c609a98Ef2"],
];
const abi = parseAbi([
  "function symbol() view returns (string)",
  "function name() view returns (string)",
  "function decimals() view returns (uint8)",
  "function totalSupply() view returns (uint256)",
  "function description() view returns (string)",
  "function latestRoundData() view returns (uint80,int256,uint256,uint256,uint80)",
]);
const enc = (fn) => encodeFunctionData({ abi, functionName: fn });
const str = (h) => decodeAbiParameters([{ type: "string" }], h)[0];
const BEACON_SLOT = "0xa3f0ad74e5423aebfd80d3ef4346578335a9a72aeaee59ff6cb3582b35133d50";

const head = await rpc("eth_getBlockByNumber", ["latest", false]);
console.log(`block ${parseInt(head.number, 16)} time ${new Date(parseInt(head.timestamp, 16) * 1000).toISOString()} chainId ${parseInt(await rpc("eth_chainId"), 16)}`);
for (const [sym, token, feed] of ASSETS) {
  const code = await rpc("eth_getCode", [token, "latest"]);
  const beacon = "0x" + (await rpc("eth_getStorageAt", [token, BEACON_SLOT, "latest"])).slice(-40);
  const tSym = str(await call(token, enc("symbol")));
  const tName = str(await call(token, enc("name")));
  const supply = BigInt(await call(token, enc("totalSupply")));
  const desc = str(await call(feed, enc("description")));
  const dec = parseInt(await call(feed, enc("decimals")), 16);
  const [rid, ans, , upd] = decodeAbiParameters(
    [{ type: "uint80" }, { type: "int256" }, { type: "uint256" }, { type: "uint256" }, { type: "uint80" }],
    await call(feed, enc("latestRoundData")),
  );
  console.log(
    [sym, token, `codehash ${keccak256(code).slice(0, 12)}…`, `beacon ${beacon}`, `symbol "${tSym}"`, `name "${tName}"`, `supply ${supply > 0n ? ">0" : "0"}`,
     "|", feed, `"${desc}"`, `dec ${dec}`, `answer ${Number(ans) / 10 ** dec}`, `round ${rid}`, `updated ${new Date(Number(upd) * 1000).toISOString()}`].join("  "),
  );
}
