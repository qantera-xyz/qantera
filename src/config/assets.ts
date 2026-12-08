/*
 * The ten stock tokens Qantera prices, each with its Chainlink USD feed on Robinhood Chain (chain 4663).
 * Every address here was read from the chain on 8 Dec 2026 (scripts/check-onchain.mjs):
 * the token is a beacon proxy of the official Robinhood stock token beacon 0xe10b6f6b…1b00 with a minted supply and the
 * symbol/name below; the feed answers description() with the same ticker, 8 decimals and a fresh round.
 * The token list comes from the official beacon's BeaconUpgraded emitters; the tickers are never used to find a token.
 */

export type StockAsset = {
  symbol: string;
  name: string;
  /** Official stock token contract (the asset id inside every Qantera round). */
  token: `0x${string}`;
  /** Chainlink standard proxy for <SYMBOL> / USD on Robinhood Chain. */
  feed: `0x${string}`;
  /** Feed description as returned by the contract. */
  feedDescription: string;
  /** Ticker at the price sources the publisher reads. */
  sourceSymbol: string;
  kind: "stock" | "etf";
};

export const ASSETS: StockAsset[] = [
  { symbol: "TSLA", name: "Tesla", token: "0x322f0929c4625ed5bad873c95208d54e1c003b2d", feed: "0x4A1166a659A55625345e9515b32adECea5547C38", feedDescription: "RHTSLA / USD", sourceSymbol: "TSLA", kind: "stock" },
  { symbol: "NVDA", name: "NVIDIA", token: "0xd0601ce157db5bdc3162bbac2a2c8af5320d9eec", feed: "0x379EC4f7C378F34a1B47E4F3cbeBCbAC3E8E9F15", feedDescription: "RHNVDA / USD", sourceSymbol: "NVDA", kind: "stock" },
  { symbol: "AAPL", name: "Apple", token: "0xaf3d76f1834a1d425780943c99ea8a608f8a93f9", feed: "0x6B22A786bAa607d76728168703a39Ea9C99f2cD0", feedDescription: "Robinhood AAPL / USD", sourceSymbol: "AAPL", kind: "stock" },
  { symbol: "META", name: "Meta Platforms", token: "0xc0d6457c16cc70d6790dd43521c899c87ce02f35", feed: "0x7C38C00C30BEe9378381E7B6135d7283356D71b1", feedDescription: "Robinhood META / USD", sourceSymbol: "META", kind: "stock" },
  { symbol: "GOOGL", name: "Alphabet Class A", token: "0x2e0847e8910a9732eb3fb1bb4b70a580adad4fe3", feed: "0xF6f373a037c30F0e5010d854385cA89185AE638b", feedDescription: "Robinhood GOOGL / USD", sourceSymbol: "GOOGL", kind: "stock" },
  { symbol: "AMZN", name: "Amazon", token: "0x12f190a9f9d7d37a250758b26824b97ce941bf54", feed: "0xD5a1508ceD74c084eBf3cBe853e2C968fB2a651C", feedDescription: "Robinhood AMZN / USD", sourceSymbol: "AMZN", kind: "stock" },
  { symbol: "MSFT", name: "Microsoft", token: "0xe93237c50d904957cf27e7b1133b510c669c2e74", feed: "0x45C3C877C15E6BA2EBB19eA114Ea508d14C1Af2E", feedDescription: "RHMSFT / USD", sourceSymbol: "MSFT", kind: "stock" },
  { symbol: "SPY", name: "SPDR S&P 500 ETF Trust", token: "0x117cc2133c37b721f49de2a7a74833232b3b4c0c", feed: "0x319724394D3A0e3669269846abE664Cd621f9f6A", feedDescription: "RHSPY / USD", sourceSymbol: "SPY", kind: "etf" },
  { symbol: "QQQ", name: "Invesco QQQ", token: "0xd5f3879160bc7c32ebb4dc785f8a4f505888de68", feed: "0x80901d846d5D7B030F26B480776EE3b29374C2ae", feedDescription: "Robinhood QQQ / USD", sourceSymbol: "QQQ", kind: "etf" },
  { symbol: "COIN", name: "Coinbase", token: "0x6330d8c3178a418788df01a47479c0ce7ccf450b", feed: "0xA3a468A452940B7D6b69991207B508c609a98Ef2", feedDescription: "Robinhood COIN / USD", sourceSymbol: "COIN", kind: "stock" },
];

export const assetBySymbol = (s: string) => ASSETS.find((a) => a.symbol.toLowerCase() === s.toLowerCase()) ?? null;
export const assetByToken = (t: string) => ASSETS.find((a) => a.token.toLowerCase() === t.toLowerCase()) ?? null;
/** The contract's asset order: the order the deploy passes them in (this list). Rounds order entries by token address. */
export const ASSET_INDEX = new Map(ASSETS.map((a, i) => [a.token.toLowerCase(), i]));
