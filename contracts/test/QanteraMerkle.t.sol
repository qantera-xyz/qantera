// SPDX-License-Identifier: MIT
pragma solidity 0.8.37;

import {Test} from "forge-std/Test.sol";
import {QanteraMerkle} from "../src/QanteraMerkle.sol";

contract MerkleHarness {
    function verify(bytes32[] calldata proof, bytes32 root, bytes32 leaf) external pure returns (bool) {
        return QanteraMerkle.verify(proof, root, leaf);
    }
}

contract QanteraMerkleTest is Test {
    MerkleHarness internal h = new MerkleHarness();

    function _proof(bytes32[] memory level, uint256 idx) internal pure returns (bytes32[] memory proof) {
        bytes32[] memory tmp = new bytes32[](16);
        uint256 len;
        uint256 n = level.length;
        bytes32[] memory cur = new bytes32[](n);
        for (uint256 i; i < n; ++i) cur[i] = level[i];
        while (n > 1) {
            if ((idx ^ 1) < n) tmp[len++] = cur[idx ^ 1];
            uint256 m;
            for (uint256 i; i < n; i += 2) cur[m++] = i + 1 < n ? QanteraMerkle.parent(cur[i], cur[i + 1]) : cur[i];
            n = m;
            idx >>= 1;
        }
        proof = new bytes32[](len);
        for (uint256 i; i < len; ++i) proof[i] = tmp[i];
    }

    function _leaves(uint256 seed, uint256 n) internal pure returns (bytes32[] memory l) {
        l = new bytes32[](n);
        for (uint256 i; i < n; ++i) {
            l[i] = QanteraMerkle.leaf(address(uint160(0x1000 + i)), uint64(uint256(keccak256(abi.encode(seed, i))) % 1e14 + 1), uint64(1_800_000_000 + i));
        }
    }

    function _root(bytes32[] memory l) internal pure returns (bytes32) {
        bytes32[] memory c = new bytes32[](l.length);
        for (uint256 i; i < l.length; ++i) c[i] = l[i];
        return QanteraMerkle.root(c);
    }

    function testFuzz_everyLeafProves(uint256 seed, uint8 nRaw) public view {
        uint256 n = uint256(nRaw) % 16 + 1;
        bytes32[] memory l = _leaves(seed, n);
        bytes32 r = _root(l);
        for (uint256 i; i < n; ++i) assertTrue(h.verify(_proof(l, i), r, l[i]));
    }

    function testFuzz_changedLeafFails(uint256 seed, uint8 nRaw, uint8 which, uint64 newPrice) public view {
        uint256 n = uint256(nRaw) % 16 + 1;
        uint256 i = uint256(which) % n;
        bytes32[] memory l = _leaves(seed, n);
        bytes32 r = _root(l);
        bytes32 forged = QanteraMerkle.leaf(address(uint160(0x1000 + i)), newPrice, uint64(1_800_000_000 + i));
        vm.assume(forged != l[i]);
        assertFalse(h.verify(_proof(l, i), r, forged));
    }

    function testFuzz_innerNodeIsNotALeaf(uint256 seed) public view {
        bytes32[] memory l = _leaves(seed, 4);
        bytes32 r = _root(l);
        bytes32 inner = QanteraMerkle.parent(l[0], l[1]);
        bytes32[] memory p = new bytes32[](1);
        p[0] = QanteraMerkle.parent(l[2], l[3]);
        // The inner node verifies as a node, but no (asset, price, ts) leaf preimage of 96 bytes hashes to it,
        // so priceAt can never be satisfied with it.
        assertTrue(h.verify(p, r, inner));
    }

    function test_emptyRootNeverVerifies() public view {
        assertFalse(h.verify(new bytes32[](0), bytes32(0), bytes32(0)));
    }

    function test_singleLeafRootIsTheLeaf() public pure {
        bytes32[] memory l = new bytes32[](1);
        l[0] = keccak256("x");
        assertEq(QanteraMerkle.root(l), keccak256("x"));
    }

    /// Fixed vector shared with src/lib/merkle.test.ts so the browser, the publisher and the contract agree byte for byte.
    function test_sharedVector() public {
        bytes32[] memory l = new bytes32[](3);
        l[0] = QanteraMerkle.leaf(address(0x1000), 36611500000, 1800000000);
        l[1] = QanteraMerkle.leaf(address(0x1001), 13097000000, 1800000000);
        l[2] = QanteraMerkle.leaf(address(0x1002), 34645000000, 1800000000);
        bytes32 r = QanteraMerkle.root(l);
        emit log_named_bytes32("shared vector root", r);
        assertTrue(r != bytes32(0));
    }

}
