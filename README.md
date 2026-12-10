# Qantera

Lending and trading apps that use stock tokens need prices on chain, and those prices are only as trustworthy as the
signature of whoever sends them. Qantera posts prices for ten Robinhood stock tokens on Robinhood Chain in signed
rounds: each round carries an ML-DSA-44 signature (NIST FIPS 204, a signature scheme designed to resist attacks from
large quantum computers), and the QanteraOracle contract checks that signature before it stores a single price. Every
price is shown next to the Chainlink feed for the same token, with the difference and the age of both.

Stock token prices on Robinhood Chain, signed with ML-DSA and checked by the contract before anyone can use them. A
post-quantum signed price feed, compared openly with Chainlink.

## Read this before anything else

This repository (https://github.com/qantera-xyz/qantera) holds the code behind https://qantera.xyz.

- **Published in stages.** This repository is released in parts, one part at a time, each one complete enough to install
  and test on its own. In it now: the contracts with their Foundry tests, the ML-DSA test fixtures and signing helper,
  the Merkle tree and round format, and the `verify-deployment` script. Not in it yet: the publisher program that
  builds, signs and sends rounds (the team runs it; its rounds are on chain); the website foundation: layout, header and
  footer, the wallet dialog, the home page with the live board, and the `/api/board`, `/api/health` and `/api/rpc`
  routes; the `/rounds` and `/asset/[symbol]` pages with the `/api/rounds` and `/api/asset/[symbol]` routes; the
  in-browser check on `/verify`, the `/integrate` and `/evidence` pages, and the `/api/proof` route; the `/token` and
  `/roadmap` pages and `/llms.txt`. The website parts in that list run on https://qantera.xyz today; until they are
  added here they cannot be checked from this repository.
- **What the contract does.** `QanteraOracle` accepts a round (Merkle root, prices, validity window, flags, signature)
  only when the root matches the prices and the ML-DSA-44 signature verifies against the registered publisher key.
  Verification runs on chain through `MLDSAKeyFactory` from
  [mldsa-solidity](https://github.com/skalenetwork/mldsa-solidity) v1.0.0 (MIT). The key can only change through a
  rotation signed by the current key, executed after a 48-hour delay.
- **Deployment status.** `QanteraOracle` and `MLDSAKeyFactory` are deployed on Robinhood Chain and verified (addresses
  under Contracts), and the publisher key is registered. The first round is on chain (block 133214075), and a forged
  round (TSLA = $1 carrying that round's signature) was refused by the contract with `BadSignature`;
  https://qantera.xyz/evidence lists both and https://qantera.xyz/rounds shows the live state.
- **Trust assumption.** One publisher run by the team signs every round. The contract checks the signature, not the
  truth of the price: a wrong price reported by both sources would still be signed. A second independent publisher is
  planned, not built.
- **Where verification happens.** In the contract, before any price is stored. The site's `/verify` page repeats the
  check in the browser with a different implementation (`@noble/post-quantum`); its code arrives in a later stage. Here,
  `forge test` runs the same cross-implementation check: signatures made with `@noble/post-quantum` must verify in the
  Solidity verifier, and changed ones must fail.
- **What nothing here claims.** Qantera does not replace Chainlink, does not promise that a price is correct, and $QANT
  carries no promised value. Planned items are listed as planned on the site's roadmap page.

## Layout

| Path | What it is |
|---|---|
| `src/config/` | `assets.ts`: the ten tokens and their Chainlink feeds, read from the chain. |
| `src/lib/` | Merkle tree and round digest (`merkle.ts`, `round.ts`), and the compiled contract ABIs and bytecode (`contracts/`). |
| `contracts/` | `QanteraOracle.sol`, `QanteraMerkle.sol`, Foundry tests (`test/`), `setup.sh` (pinned dependencies), `gas-report.txt`. |
| `scripts/` | `verify-deployment`, contract artifacts, ML-DSA test fixtures and signing helper, a local anvil deploy, an on-chain address check. |

## Run the tests

Node.js 20 or newer.

```
npm install
npm run typecheck
npm test
```

Contracts use [Foundry](https://book.getfoundry.sh/):

```
cd contracts
bash setup.sh
forge test
```

The fork tests read the real stock tokens and Chainlink feeds; they run when a Robinhood Chain RPC is given: `forge test
--match-contract QanteraFork --fork-url <Robinhood Chain RPC> --evm-version cancun`.

### What was checked for this snapshot

8 Dec 2026, Node.js 25, forge 1.5.1, solc 0.8.37, using only the files of this stage in a fresh directory:

- `npm run typecheck`: exit 0. `npm test`: 6 tests, 6 pass, 0 fail (Merkle tree and round digest).
- `forge test`: 64 passed, 0 failed (ML-DSA cross-implementation 15, oracle unit and hostile cases 36, Merkle 6,
  invariants 4, fork 3, which return early when no fork is active). Fork run against Robinhood Chain mainnet state: 3
  passed.
- ML-DSA-44 cross-implementation: signatures made with `@noble/post-quantum` 0.7.1 verify in the Solidity verifier on
  both paths; tampered messages, other keys, a non-empty context and HashML-DSA signatures are refused.
- On mainnet: round 1 posted by the publisher (tx `0x5db7737c…4aef200`), and a forged round reverted with `BadSignature`
  (tx `0x401cdcdd…e75877c3`), confirmed by replaying it with `eth_call` at the block before.

## Look at the site

The site code arrives in a later stage of this repository. Until then, the running site is https://qantera.xyz.

## Contracts

| Contract | Address | Explorer |
|---|---|---|
| `QanteraOracle` | `0x734f96f2aebbf60ab34f1909f1b4227920889ee8` | [Blockscout](https://robinhoodchain.blockscout.com/address/0x734f96f2aebbf60ab34f1909f1b4227920889ee8?tab=contract) |
| `MLDSAKeyFactory` (mldsa-solidity v1.0.0) | `0x2c82171651a99b50dbc5011eac0998b05f560cea` | [Blockscout](https://robinhoodchain.blockscout.com/address/0x2c82171651a99b50dbc5011eac0998b05f560cea?tab=contract) |

Both are deployed on Robinhood Chain (chain id 4663) and their source is verified on Blockscout and Sourcify (full
match).

`QanteraOracle` stores the latest price of each listed token and the root of every accepted round, so any older price
can be proven with `priceAt`. It has no admin who can write a price, no fee, no upgrade path, and holds no funds. The
deployer can register the first publisher key once and has no other power. Reads: `latestPrice`,
`latestPriceNoOlderThan`, `priceAt`, `getRound`, `compareWithChainlink`.

## Verify a deployment

```
npm run verify-deployment -- --oracle <address> --oracle-tx <creation tx> --factory-tx <factory creation tx>
```

The script reads only the chain: chain id 4663, the oracle's creation input equals this repository's compiled bytecode,
its constructor arguments equal `src/config/assets.ts`, `KEY_FACTORY` is the deployed factory with the pinned bytecode,
the asset list read back matches, and the publisher key is registered and precomputed. It prints PASS or FAIL per check
and exits non-zero on any failure. `VERIFY_RPC_URL` overrides the RPC.

## Add the network to your wallet

| Field | Value |
|---|---|
| Network | Robinhood Chain |
| Chain ID | 4663 |
| Currency | ETH |
| RPC | https://rpc.mainnet.chain.robinhood.com |
| Explorer | https://robinhoodchain.blockscout.com |

Reading the contracts never needs a wallet.

## Data sources and limits

- **Robinhood Chain RPC**: `verify-deployment` and `check-onchain` read the chain through the official RPC
  (`scripts/rhrpc.mjs` resolves its host over DNS-over-HTTPS); `VERIFY_RPC_URL` points `verify-deployment` at another
  RPC.
- **Gas**: ML-DSA verification costs millions of gas per round. Measured numbers from the Foundry runs are in
  `contracts/gas-report.txt`; mainnet numbers come only from receipts once rounds exist.

## Token

$QANT is the Qantera token on Robinhood Chain. Contract address: `0x1a5d34edc2aa1e7ac4adf187702aac4f66fb38c3` (shown on https://qantera.xyz/token). It has no
promised value and is not needed to read prices. Token features (paid faster rounds, paid extra assets) are a concept
and are not built.

## Deploy your own

1. Run `bash setup.sh && forge test` in `contracts/`, then `npm run contracts:artifacts` after `forge build`.
2. Deploy `MLDSAKeyFactory`, then `QanteraOracle(factory, assets)` with the ten assets from `src/config/assets.ts`; run
   `registerA` and `registerT` on the factory with the publisher public key, then `registerPublisher(publicKey)` on the
   oracle, with any tool that sends the compiled bytecode from `src/lib/contracts/bytecode.json`
   (`scripts/deploy-anvil.mjs` shows the full sequence on a local chain).
3. Run `npm run verify-deployment` with the oracle address and both creation transactions.
4. The publisher and the site arrive in later stages of this repository.

| Variable | What it is for | Format |
|---|---|---|
| `VERIFY_RPC_URL` | `verify-deployment` only: another Robinhood Chain RPC (optional) | `https://…` |

## Contributing

Fork the repository, branch from `main`, and run `npm run typecheck` and `npm test`, and `bash setup.sh && forge test`
in `contracts/` before opening a pull request. For a bug, open an issue with the expected and actual behavior and
minimal steps. Keep private keys, seed phrases and environment values out of issues.

## Security

Please do not open a public issue for a suspected vulnerability. Use GitHub private vulnerability reporting: open the
**Security** tab of this repository and choose **Report a vulnerability**. The contracts and the scripts in this
repository are in scope; wallets, RPC providers, explorers, price sources and launchpads are not. There is no bug
bounty.

## Notices and license

This project's original code is released under the [MIT License](LICENSE). `contracts/setup.sh` fetches mldsa-solidity
(MIT, Copyright (c) 2026 SKALE Labs) at a pinned commit; see `contracts/NOTICE`. Chainlink and Robinhood are named only
to describe the data sources and the chain; Qantera is not affiliated with either. The Qantera name, logo and artwork
belong to the project and are not licensed for reuse as a brand.