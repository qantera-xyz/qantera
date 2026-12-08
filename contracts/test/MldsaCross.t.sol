// SPDX-License-Identifier: MIT
pragma solidity 0.8.37;

import {Test, console2} from "forge-std/Test.sol";
import {stdJson} from "forge-std/StdJson.sol";
import {ML_DSA_44} from "mldsa-solidity/IMLDSAVerifier.sol";
import {MLDSAVerifier} from "mldsa-solidity/MLDSAVerifier.sol";
import {MLDSAKeyFactory} from "mldsa-solidity/MLDSAKeyFactory.sol";

// Cross-implementation check: signatures made in JavaScript by the noble post-quantum library (used by our publisher and
// the browser) must verify in the Solidity verifier, and every tampered case must fail, on both the
// precomputed (factory) path and the full path.
contract MldsaCrossTest is Test {
    using stdJson for string;

    string internal fx;
    MLDSAKeyFactory internal factory;
    MLDSAVerifier internal fast; // consults the factory
    MLDSAVerifier internal full; // address(0): always the full computation

    bytes internal pkA;
    bytes internal pkB;
    bytes internal digest;

    function setUp() public {
        fx = vm.readFile("test/fixtures/mldsa44-cross.json");
        pkA = fx.readBytes(".pkA");
        pkB = fx.readBytes(".pkB");
        digest = fx.readBytes(".digest");
        factory = new MLDSAKeyFactory();
        fast = new MLDSAVerifier(address(factory));
        full = new MLDSAVerifier(address(0));
        factory.registerA(ML_DSA_44, pkA);
        factory.registerT(ML_DSA_44, pkA);
    }

    function _both(bytes memory pk, bytes memory msg_, bytes memory sig) internal view returns (bool a, bool b, bool c) {
        a = full.verify(ML_DSA_44, pk, msg_, sig);
        b = fast.verify(ML_DSA_44, pk, msg_, sig);
        c = factory.verify(ML_DSA_44, keccak256(pk), msg_, sig);
    }

    function test_keyIsRegisteredForFastPath() public view {
        assertTrue(factory.isRegistered(ML_DSA_44, keccak256(pkA)));
        assertFalse(factory.isRegistered(ML_DSA_44, keccak256(pkB)));
        assertEq(pkA.length, 1312);
    }

    function test_nobleSignatureVerifies() public view {
        (bool a, bool b, bool c) = _both(pkA, digest, fx.readBytes(".sig"));
        assertTrue(a, "full path");
        assertTrue(b, "fast path");
        assertTrue(c, "factory by hash");
    }

    function test_nobleDeterministicSignatureVerifies() public view {
        (bool a, bool b, bool c) = _both(pkA, digest, fx.readBytes(".sigDeterministic"));
        assertTrue(a && b && c);
    }

    function test_nobleLongMessageVerifies() public view {
        (bool a, bool b, bool c) = _both(pkA, fx.readBytes(".longMessage"), fx.readBytes(".sigLong"));
        assertTrue(a && b && c);
    }

    function test_flippedSignatureBitFails() public view {
        (bool a, bool b, bool c) = _both(pkA, digest, fx.readBytes(".sigFlipped"));
        assertFalse(a || b || c);
    }

    function test_flippedHintByteFails() public view {
        (bool a, bool b, bool c) = _both(pkA, digest, fx.readBytes(".sigFlippedHint"));
        assertFalse(a || b || c);
    }

    function test_changedMessageFails() public view {
        (bool a, bool b, bool c) = _both(pkA, fx.readBytes(".otherDigest"), fx.readBytes(".sig"));
        assertFalse(a || b || c);
    }

    function test_otherKeysSignatureFails() public view {
        (bool a, bool b, bool c) = _both(pkA, digest, fx.readBytes(".sigByB"));
        assertFalse(a || b || c);
    }

    function test_contextSignatureFailsUnderEmptyContext() public view {
        (bool a, bool b, bool c) = _both(pkA, digest, fx.readBytes(".sigWithContext"));
        assertFalse(a || b || c);
    }

    function test_hashMldsaSignatureFailsUnderPureVerify() public view {
        (bool a, bool b, bool c) = _both(pkA, digest, fx.readBytes(".sigPrehashSha256"));
        assertFalse(a || b || c);
    }

    function test_truncatedSignatureIsFalseNotRevert() public view {
        bytes memory sig = fx.readBytes(".sig");
        bytes memory cut = new bytes(sig.length - 1);
        for (uint256 i; i < cut.length; ++i) cut[i] = sig[i];
        (bool a, bool b, bool c) = _both(pkA, digest, cut);
        assertFalse(a || b || c);
    }

    /// Live round trip through Node for fresh digests (vm.ffi), including a one-byte change of the message.
    function testFuzz_liveNobleSignatures(bytes32 d) public {
        vm.assume(d != bytes32(0));
        bytes32 seed = keccak256("qantera public test key A");
        bytes memory sig = _sign(seed, abi.encodePacked(d));
        assertTrue(factory.verify(ML_DSA_44, keccak256(pkA), abi.encodePacked(d), sig));
        bytes32 d2 = d ^ bytes32(uint256(1));
        assertFalse(factory.verify(ML_DSA_44, keccak256(pkA), abi.encodePacked(d2), sig));
    }

    function test_ffiPublicKeyMatchesFixture() public {
        string[] memory cmd = new string[](4);
        cmd[0] = "node";
        cmd[1] = "../scripts/mldsa-sign.mjs";
        cmd[2] = "pk";
        cmd[3] = vm.toString(keccak256("qantera public test key A"));
        assertEq(keccak256(vm.ffi(cmd)), keccak256(pkA));
    }

    function test_gas_verifyFastPath() public view {
        bytes memory sig = fx.readBytes(".sig");
        uint256 g = gasleft();
        bool ok = factory.verify(ML_DSA_44, keccak256(pkA), digest, sig);
        g -= gasleft();
        assertTrue(ok);
        console2.log("ML-DSA-44 verify, precomputed key (execution gas)", g);
    }

    function test_gas_verifyFullPath() public view {
        bytes memory sig = fx.readBytes(".sig");
        uint256 g = gasleft();
        bool ok = full.verify(ML_DSA_44, pkA, digest, sig);
        g -= gasleft();
        assertTrue(ok);
        console2.log("ML-DSA-44 verify, full computation (execution gas)", g);
    }

    function _sign(bytes32 seed, bytes memory msg_) internal returns (bytes memory) {
        string[] memory cmd = new string[](5);
        cmd[0] = "node";
        cmd[1] = "../scripts/mldsa-sign.mjs";
        cmd[2] = "sign";
        cmd[3] = vm.toString(seed);
        cmd[4] = vm.toString(msg_);
        return vm.ffi(cmd);
    }
}
