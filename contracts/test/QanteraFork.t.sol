// SPDX-License-Identifier: MIT
pragma solidity 0.8.37;

import {Test} from "forge-std/Test.sol";
import {ML_DSA_44} from "mldsa-solidity/IMLDSAVerifier.sol";
import {MLDSAKeyFactory} from "mldsa-solidity/MLDSAKeyFactory.sol";
import {QanteraOracle, IQanteraKeyFactory} from "../src/QanteraOracle.sol";
import {QanteraMerkle} from "../src/QanteraMerkle.sol";

interface IERC20Meta {
    function symbol() external view returns (string memory);
    function totalSupply() external view returns (uint256);
}

interface IFeed {
    function description() external view returns (string memory);
    function decimals() external view returns (uint8);
    function latestRoundData() external view returns (uint80, int256, uint256, uint256, uint80);
}

/// Fork test against Robinhood Chain mainnet (chain 4663): the ten real stock tokens and their real Chainlink feeds.
/// Run: node scripts/rpc-relay.mjs & forge test --match-contract QanteraFork --fork-url http://127.0.0.1:49411 --evm-version cancun
/// Skips itself when no fork is active.
contract QanteraForkTest is Test {
    bytes32 internal constant SEED_A = keccak256("qantera public test key A");

    address[10] internal TOKENS = [
        0x322F0929c4625eD5bAd873c95208D54E1c003b2d, // TSLA
        0xd0601CE157Db5bdC3162BbaC2a2C8aF5320D9EEC, // NVDA
        0xaF3D76f1834A1d425780943C99Ea8A608f8a93f9, // AAPL
        0xc0D6457C16Cc70d6790Dd43521C899C87ce02f35, // META
        0x2e0847E8910a9732eB3fb1bb4b70a580ADAD4FE3, // GOOGL
        0x12f190a9F9d7D37a250758b26824B97CE941bF54, // AMZN
        0xe93237C50D904957Cf27E7B1133b510C669c2e74, // MSFT
        0x117cc2133c37B721F49dE2A7a74833232B3B4C0C, // SPY
        0xD5f3879160bc7c32ebb4dC785F8a4F505888de68, // QQQ
        0x6330D8C3178a418788dF01a47479c0ce7CCF450b //  COIN
    ];
    address[10] internal FEEDS = [
        0x4A1166a659A55625345e9515b32adECea5547C38,
        0x379EC4f7C378F34a1B47E4F3cbeBCbAC3E8E9F15,
        0x6B22A786bAa607d76728168703a39Ea9C99f2cD0,
        0x7C38C00C30BEe9378381E7B6135d7283356D71b1,
        0xF6f373a037c30F0e5010d854385cA89185AE638b,
        0xD5a1508ceD74c084eBf3cBe853e2C968fB2a651C,
        0x45C3C877C15E6BA2EBB19eA114Ea508d14C1Af2E,
        0x319724394D3A0e3669269846abE664Cd621f9f6A,
        0x80901d846d5D7B030F26B480776EE3b29374C2ae,
        0xA3a468A452940B7D6b69991207B508c609a98Ef2
    ];
    string[10] internal SYMS = ["TSLA", "NVDA", "AAPL", "META", "GOOGL", "AMZN", "MSFT", "SPY", "QQQ", "COIN"];

    MLDSAKeyFactory internal factory;
    QanteraOracle internal oracle;
    bool internal forked;

    function setUp() public {
        forked = block.chainid == 4663;
        if (!forked) return;
        factory = new MLDSAKeyFactory();
        bytes memory pk = _pk();
        factory.registerA(ML_DSA_44, pk);
        factory.registerT(ML_DSA_44, pk);
        QanteraOracle.Asset[] memory list = new QanteraOracle.Asset[](10);
        for (uint256 i; i < 10; ++i) list[i] = QanteraOracle.Asset(TOKENS[i], FEEDS[i], bytes32(bytes(SYMS[i])));
        oracle = new QanteraOracle(IQanteraKeyFactory(address(factory)), list);
        oracle.registerPublisher(pk);
    }

    function test_fork_tokensAndFeedsAreReal() public view {
        if (!forked) return;
        for (uint256 i; i < 10; ++i) {
            assertEq(IERC20Meta(TOKENS[i]).symbol(), SYMS[i]);
            assertGt(IERC20Meta(TOKENS[i]).totalSupply(), 0);
            assertEq(IFeed(FEEDS[i]).decimals(), 8);
            (, int256 a,, uint256 upd,) = IFeed(FEEDS[i]).latestRoundData();
            assertGt(a, 0);
            assertGt(upd, block.timestamp - 4 days); // 24 h heartbeat, plus weekends
        }
    }

    /// Posts the live Chainlink answers as a signed round, then a round 1% above, and reads the comparison on-chain.
    function test_fork_roundAgainstLiveChainlink() public {
        if (!forked) return;
        QanteraOracle.Entry[] memory e = _sortedEntriesFromFeeds(0);
        _postSigned(e);
        for (uint256 i; i < 10; ++i) {
            (uint256 q,, int256 cl,, int256 bps) = oracle.compareWithChainlink(TOKENS[i]);
            assertEq(int256(q), cl);
            assertEq(bps, 0);
        }
        vm.warp(block.timestamp + 60);
        e = _sortedEntriesFromFeeds(100); // +1.00%
        uint256 g = gasleft();
        _postSigned(e);
        emit log_named_uint("fork: postRound, 10 real assets (execution gas, includes the external ffi cheatcode cost of the helper)", g - gasleft());
        for (uint256 i; i < 10; ++i) {
            (,,,, int256 bps) = oracle.compareWithChainlink(TOKENS[i]);
            assertApproxEqAbs(bps, 100, 1);
        }
    }

    function test_fork_forgedRoundRejected() public {
        if (!forked) return;
        QanteraOracle.Entry[] memory e = _sortedEntriesFromFeeds(0);
        uint64 vu = uint64(block.timestamp + 600);
        bytes32 root = _root(e);
        bytes memory sig = _sign(oracle.roundDigest(1, root, vu, 0));
        e[0].price = 1e8;
        bytes32 forged = _root(e);
        vm.expectRevert(QanteraOracle.BadSignature.selector);
        oracle.postRound(forged, e, vu, 0, sig);
    }

    function _sortedEntriesFromFeeds(int256 bpsUp) internal view returns (QanteraOracle.Entry[] memory e) {
        e = new QanteraOracle.Entry[](10);
        for (uint256 i; i < 10; ++i) {
            (, int256 a,, uint256 upd,) = IFeed(FEEDS[i]).latestRoundData();
            e[i] = QanteraOracle.Entry(TOKENS[i], uint64(uint256(a + (a * bpsUp) / 10_000)), uint64(upd > block.timestamp ? block.timestamp : upd));
            if (bpsUp != 0) e[i].ts = uint64(block.timestamp - 1);
        }
        for (uint256 i = 1; i < 10; ++i) {
            for (uint256 j = i; j > 0 && e[j - 1].asset > e[j].asset; --j) (e[j - 1], e[j]) = (e[j], e[j - 1]);
        }
    }

    function _postSigned(QanteraOracle.Entry[] memory e) internal {
        uint64 vu = uint64(block.timestamp + 600);
        bytes32 root = _root(e);
        bytes memory sig = _sign(oracle.roundDigest(oracle.latestRoundId() + 1, root, vu, 0));
        oracle.postRound(root, e, vu, 0, sig);
    }

    function _root(QanteraOracle.Entry[] memory e) internal pure returns (bytes32) {
        bytes32[] memory l = new bytes32[](e.length);
        for (uint256 i; i < e.length; ++i) l[i] = QanteraMerkle.leaf(e[i].asset, e[i].price, e[i].ts);
        return QanteraMerkle.root(l);
    }

    function _pk() internal returns (bytes memory) {
        string[] memory cmd = new string[](4);
        (cmd[0], cmd[1], cmd[2], cmd[3]) = ("node", "../scripts/mldsa-sign.mjs", "pk", vm.toString(SEED_A));
        return vm.ffi(cmd);
    }

    function _sign(bytes32 digest) internal returns (bytes memory) {
        string[] memory cmd = new string[](5);
        (cmd[0], cmd[1], cmd[2], cmd[3], cmd[4]) =
            ("node", "../scripts/mldsa-sign.mjs", "sign", vm.toString(SEED_A), vm.toString(abi.encodePacked(digest)));
        return vm.ffi(cmd);
    }
}
