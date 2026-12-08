// SPDX-License-Identifier: MIT
pragma solidity 0.8.37;

import {Test} from "forge-std/Test.sol";
import {ML_DSA_44} from "mldsa-solidity/IMLDSAVerifier.sol";
import {MLDSAKeyFactory} from "mldsa-solidity/MLDSAKeyFactory.sol";
import {QanteraOracle, IQanteraKeyFactory} from "../../src/QanteraOracle.sol";
import {QanteraMerkle} from "../../src/QanteraMerkle.sol";

contract MockFeed {
    uint8 public decimals;
    int256 public answer;
    uint256 public updatedAt;

    constructor(uint8 d, int256 a, uint256 u) {
        decimals = d;
        answer = a;
        updatedAt = u;
    }

    function set(int256 a, uint256 u) external {
        answer = a;
        updatedAt = u;
    }

    function latestRoundData() external view returns (uint80, int256, uint256, uint256, uint80) {
        return (1, answer, updatedAt, updatedAt, 1);
    }
}

/// Shared setup: the real MLDSAKeyFactory from the dependency, two test keys signed in Node via vm.ffi.
abstract contract QanteraBase is Test {
    bytes32 internal constant SEED_A = keccak256("qantera public test key A");
    bytes32 internal constant SEED_B = keccak256("qantera public test key B");
    bytes32 internal constant SEED_C = keccak256("qantera public test key C");

    MLDSAKeyFactory internal factory;
    QanteraOracle internal oracle;
    address internal deployer = address(0xD3);
    address[] internal tokens;
    MockFeed[] internal feeds;
    bytes internal pkA;
    bytes internal pkB;
    bytes internal pkC;

    function _pk(bytes32 seed) internal returns (bytes memory) {
        string[] memory cmd = new string[](4);
        cmd[0] = "node";
        cmd[1] = "../scripts/mldsa-sign.mjs";
        cmd[2] = "pk";
        cmd[3] = vm.toString(seed);
        return vm.ffi(cmd);
    }

    function _sign(bytes32 seed, bytes32 digest) internal returns (bytes memory) {
        string[] memory cmd = new string[](5);
        cmd[0] = "node";
        cmd[1] = "../scripts/mldsa-sign.mjs";
        cmd[2] = "sign";
        cmd[3] = vm.toString(seed);
        cmd[4] = vm.toString(abi.encodePacked(digest));
        return vm.ffi(cmd);
    }

    function _precompute(bytes memory pk) internal {
        factory.registerA(ML_DSA_44, pk);
        factory.registerT(ML_DSA_44, pk);
    }

    function setUp() public virtual {
        vm.warp(1_800_000_000);
        factory = new MLDSAKeyFactory();
        pkA = _pk(SEED_A);
        pkB = _pk(SEED_B);
        pkC = _pk(SEED_C);
        _precompute(pkA);
        _precompute(pkB);
        // Ascending token addresses so tests can build sorted rounds by index.
        QanteraOracle.Asset[] memory list = new QanteraOracle.Asset[](3);
        bytes32[3] memory syms = [bytes32("TSLA"), bytes32("NVDA"), bytes32("AAPL")];
        for (uint256 i; i < 3; ++i) {
            address t = address(uint160(0x1000 + i));
            tokens.push(t);
            MockFeed f = new MockFeed(8, int256(100e8 * (i + 1)), block.timestamp - 60);
            feeds.push(f);
            list[i] = QanteraOracle.Asset(t, address(f), syms[i]);
        }
        vm.prank(deployer);
        oracle = new QanteraOracle(IQanteraKeyFactory(address(factory)), list);
        vm.prank(deployer);
        oracle.registerPublisher(pkA);
    }

    function _entries(uint64[3] memory prices, uint64 ts) internal view returns (QanteraOracle.Entry[] memory e) {
        uint256 n;
        for (uint256 i; i < 3; ++i) if (prices[i] != 0) n++;
        e = new QanteraOracle.Entry[](n);
        uint256 k;
        for (uint256 i; i < 3; ++i) {
            if (prices[i] != 0) e[k++] = QanteraOracle.Entry(tokens[i], prices[i], ts);
        }
    }

    function _root(QanteraOracle.Entry[] memory e) internal pure returns (bytes32) {
        bytes32[] memory leaves = new bytes32[](e.length);
        for (uint256 i; i < e.length; ++i) leaves[i] = QanteraMerkle.leaf(e[i].asset, e[i].price, e[i].ts);
        return QanteraMerkle.root(leaves);
    }

    function _signedRound(bytes32 seed, QanteraOracle.Entry[] memory e, uint64 validUntil, uint8 flags)
        internal
        returns (bytes32 root, bytes memory sig)
    {
        root = _root(e);
        sig = _sign(seed, oracle.roundDigest(oracle.latestRoundId() + 1, root, validUntil, flags));
    }

    function _post(bytes32 seed, uint64[3] memory prices, uint64 ts, uint8 flags) internal returns (uint64) {
        QanteraOracle.Entry[] memory e = _entries(prices, ts);
        uint64 vu = uint64(block.timestamp + 600);
        (bytes32 root, bytes memory sig) = _signedRound(seed, e, vu, flags);
        return oracle.postRound(root, e, vu, flags, sig);
    }

    /// Proof for leaf `idx` in the same tree shape as QanteraMerkle.root (odd node carried up).
    function _proof(bytes32[] memory level, uint256 idx) internal pure returns (bytes32[] memory proof) {
        bytes32[] memory tmp = new bytes32[](16);
        uint256 len;
        uint256 n = level.length;
        bytes32[] memory cur = new bytes32[](n);
        for (uint256 i; i < n; ++i) cur[i] = level[i];
        while (n > 1) {
            uint256 sib = idx ^ 1;
            if (sib < n) tmp[len++] = cur[sib];
            uint256 m;
            for (uint256 i; i < n; i += 2) cur[m++] = i + 1 < n ? QanteraMerkle.parent(cur[i], cur[i + 1]) : cur[i];
            n = m;
            idx >>= 1;
        }
        proof = new bytes32[](len);
        for (uint256 i; i < len; ++i) proof[i] = tmp[i];
    }
}
