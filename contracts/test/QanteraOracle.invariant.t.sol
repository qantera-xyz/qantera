// SPDX-License-Identifier: MIT
pragma solidity 0.8.37;

import {QanteraBase} from "./utils/QanteraBase.sol";
import {QanteraOracle} from "../src/QanteraOracle.sol";
import {QanteraMerkle} from "../src/QanteraMerkle.sol";
import {MLDSAKeyFactory} from "mldsa-solidity/MLDSAKeyFactory.sol";
import {Test} from "forge-std/Test.sol";

/// Drives the oracle with signed rounds (some by the right key, some by the wrong one, some tampered), rotations and
/// time jumps, while tracking what SHOULD be stored.
contract OracleHandler is Test {
    QanteraOracle public oracle;
    address[] public tokens;
    bytes32 public seedCurrent;
    bytes32 public seedOther;
    bytes public pkOther;
    bytes32 public seedAfterRotation;

    uint64 public accepted;
    mapping(address => uint64) public ghostPrice;
    mapping(address => uint64) public ghostTs;
    mapping(address => uint64) public ghostRound;
    bool public forgedAccepted;

    constructor(QanteraOracle o, address[] memory t, bytes32 a, bytes32 b, bytes memory pkB) {
        oracle = o;
        tokens = t;
        seedCurrent = a;
        seedOther = b;
        pkOther = pkB;
    }

    function _sign(bytes32 seed, bytes32 digest) internal returns (bytes memory) {
        string[] memory cmd = new string[](5);
        (cmd[0], cmd[1], cmd[2], cmd[3], cmd[4]) =
            ("node", "../scripts/mldsa-sign.mjs", "sign", vm.toString(seed), vm.toString(abi.encodePacked(digest)));
        return vm.ffi(cmd);
    }

    function _entries(uint256 r, uint64 ts) internal view returns (QanteraOracle.Entry[] memory e) {
        uint256 mask = r % 8;
        uint256 n;
        for (uint256 i; i < 3; ++i) if (mask & (1 << i) != 0) n++;
        e = new QanteraOracle.Entry[](n);
        uint256 k;
        for (uint256 i; i < 3; ++i) {
            if (mask & (1 << i) != 0) e[k++] = QanteraOracle.Entry(tokens[i], uint64(uint256(keccak256(abi.encode(r, i))) % 1e13 + 1), ts);
        }
    }

    function _root(QanteraOracle.Entry[] memory e) internal pure returns (bytes32) {
        bytes32[] memory l = new bytes32[](e.length);
        for (uint256 i; i < e.length; ++i) l[i] = QanteraMerkle.leaf(e[i].asset, e[i].price, e[i].ts);
        return QanteraMerkle.root(l);
    }

    function postGood(uint256 r) external {
        uint64 ts = uint64(block.timestamp);
        QanteraOracle.Entry[] memory e = _entries(r, ts);
        uint64 vu = uint64(block.timestamp + 300);
        bytes32 root = _root(e);
        bytes memory sig = _sign(seedCurrent, oracle.roundDigest(oracle.latestRoundId() + 1, root, vu, uint8(r & 1)));
        oracle.postRound(root, e, vu, uint8(r & 1), sig);
        accepted++;
        for (uint256 i; i < e.length; ++i) {
            ghostPrice[e[i].asset] = e[i].price;
            ghostTs[e[i].asset] = e[i].ts;
            ghostRound[e[i].asset] = oracle.latestRoundId();
        }
    }

    function postWrongKey(uint256 r) external {
        QanteraOracle.Entry[] memory e = _entries(r | 1, uint64(block.timestamp));
        uint64 vu = uint64(block.timestamp + 300);
        bytes32 root = _root(e);
        bytes memory sig = _sign(seedOther, oracle.roundDigest(oracle.latestRoundId() + 1, root, vu, 0));
        try oracle.postRound(root, e, vu, 0, sig) {
            forgedAccepted = true;
        } catch {}
    }

    function postTampered(uint256 r, uint64 forgedPrice) external {
        QanteraOracle.Entry[] memory e = _entries(r | 1, uint64(block.timestamp));
        uint64 vu = uint64(block.timestamp + 300);
        bytes memory sig = _sign(seedCurrent, oracle.roundDigest(oracle.latestRoundId() + 1, _root(e), vu, 0));
        if (forgedPrice == 0 || forgedPrice == e[0].price) forgedPrice = e[0].price + 1;
        e[0].price = forgedPrice;
        bytes32 forgedRoot = _root(e);
        try oracle.postRound(forgedRoot, e, vu, 0, sig) {
            forgedAccepted = true;
        } catch {}
    }

    function wait(uint32 s) external {
        vm.warp(block.timestamp + (s % 12 hours) + 1);
    }

    function rotate() external {
        (bytes32 pending,,) = oracle.pendingRotation();
        if (pending == bytes32(0) && seedAfterRotation == bytes32(0)) {
            bytes memory sig = _sign(seedCurrent, oracle.rotateDigest(keccak256(pkOther), oracle.rotationNonce()));
            oracle.proposeKeyRotation(pkOther, sig);
        } else if (pending != bytes32(0)) {
            try oracle.executeKeyRotation() {
                seedAfterRotation = seedOther;
                (seedCurrent, seedOther) = (seedOther, seedCurrent);
            } catch {}
        }
    }
}

contract QanteraOracleInvariantTest is QanteraBase {
    OracleHandler internal handler;
    bytes32 internal initialKey;

    function setUp() public override {
        super.setUp();
        handler = new OracleHandler(oracle, tokens, SEED_A, SEED_B, pkB);
        initialKey = oracle.publisherKeyHash();
        targetContract(address(handler));
    }

    /// forge-config: default.invariant.runs = 6
    /// forge-config: default.invariant.depth = 10
    function invariant_noForgedRoundEverAccepted() public view {
        assertFalse(handler.forgedAccepted());
    }

    /// forge-config: default.invariant.runs = 6
    /// forge-config: default.invariant.depth = 10
    function invariant_roundCountEqualsAcceptedSignedRounds() public view {
        assertEq(oracle.latestRoundId(), handler.accepted());
    }

    /// forge-config: default.invariant.runs = 6
    /// forge-config: default.invariant.depth = 10
    function invariant_storedPricesEqualLastSignedEntries() public view {
        for (uint256 i; i < tokens.length; ++i) {
            (uint256 p, uint256 at, uint256 rid) = oracle.latestPrice(tokens[i]);
            assertEq(p, handler.ghostPrice(tokens[i]));
            assertEq(at, handler.ghostTs(tokens[i]));
            assertEq(rid, handler.ghostRound(tokens[i]));
        }
    }

    /// forge-config: default.invariant.runs = 6
    /// forge-config: default.invariant.depth = 10
    function invariant_keyIsAOrBOnly() public view {
        bytes32 k = oracle.publisherKeyHash();
        assertTrue(k == keccak256(pkA) || k == keccak256(pkB));
    }
}
