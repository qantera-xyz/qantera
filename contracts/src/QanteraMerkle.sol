// SPDX-License-Identifier: MIT
pragma solidity 0.8.37;

/// @title QanteraMerkle
/// @notice The round tree used by QanteraOracle. Leaves are keccak256(abi.encode(asset, price, ts)) in strictly ascending
///         asset order; a parent is keccak256 of its two children sorted ascending (commutative, so a proof needs no
///         left/right bits); an odd node at the end of a level is carried up unchanged. A leaf preimage is 96 bytes and a
///         parent preimage 64 bytes, so a parent can never be presented as a leaf. The browser and the publisher build
///         the same tree (src/lib/merkle.ts).
library QanteraMerkle {
    function leaf(address asset, uint64 price, uint64 ts) internal pure returns (bytes32) {
        return keccak256(abi.encode(asset, price, ts));
    }

    function parent(bytes32 a, bytes32 b) internal pure returns (bytes32 h) {
        (bytes32 lo, bytes32 hi) = a < b ? (a, b) : (b, a);
        assembly ("memory-safe") {
            mstore(0x00, lo)
            mstore(0x20, hi)
            h := keccak256(0x00, 0x40)
        }
    }

    /// @dev Consumes `nodes` (overwritten level by level). Returns bytes32(0) for an empty list.
    function root(bytes32[] memory nodes) internal pure returns (bytes32) {
        uint256 n = nodes.length;
        if (n == 0) return bytes32(0);
        while (n > 1) {
            uint256 m;
            for (uint256 i; i < n; i += 2) {
                nodes[m++] = i + 1 < n ? parent(nodes[i], nodes[i + 1]) : nodes[i];
            }
            n = m;
        }
        return nodes[0];
    }

    function verify(bytes32[] calldata proof, bytes32 rootHash, bytes32 node) internal pure returns (bool) {
        for (uint256 i; i < proof.length; ++i) {
            node = parent(node, proof[i]);
        }
        return node == rootHash && rootHash != bytes32(0);
    }
}
