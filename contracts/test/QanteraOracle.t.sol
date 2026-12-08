// SPDX-License-Identifier: MIT
pragma solidity 0.8.37;

import {QanteraBase, MockFeed} from "./utils/QanteraBase.sol";
import {QanteraOracle, IQanteraKeyFactory} from "../src/QanteraOracle.sol";
import {QanteraMerkle} from "../src/QanteraMerkle.sol";

contract QanteraOracleTest is QanteraBase {
    event RoundPosted(
        uint64 indexed roundId,
        bytes32 indexed root,
        address indexed relayer,
        uint64 validUntil,
        uint8 flags,
        uint16 skippedMask,
        bytes32 keyHash,
        QanteraOracle.Entry[] entries
    );

    uint64 internal T;

    function setUp() public override {
        super.setUp();
        T = uint64(block.timestamp - 30);
    }

    // ── registration ──────────────────────────────────────────────────────────

    function test_registerSetsKeyAndLocksDeployer() public {
        assertEq(oracle.publisherKeyHash(), keccak256(pkA));
        vm.prank(deployer);
        vm.expectRevert(QanteraOracle.AlreadyRegistered.selector);
        oracle.registerPublisher(pkB);
    }

    function test_registerOnlyDeployer() public {
        QanteraOracle o = _fresh();
        vm.prank(address(0xBAD));
        vm.expectRevert(QanteraOracle.NotDeployer.selector);
        o.registerPublisher(pkA);
    }

    function test_registerNeedsPrecomputedKey() public {
        QanteraOracle o = _fresh();
        vm.prank(deployer);
        vm.expectRevert(QanteraOracle.KeyNotPrecomputed.selector);
        o.registerPublisher(pkC);
    }

    function test_registerRejectsWrongLength() public {
        QanteraOracle o = _fresh();
        vm.prank(deployer);
        vm.expectRevert(QanteraOracle.BadPublicKey.selector);
        o.registerPublisher(hex"1234");
    }

    function test_noRoundBeforeRegistration() public {
        QanteraOracle o = _fresh();
        QanteraOracle.Entry[] memory e = _entries([uint64(1e8), 0, 0], T);
        vm.expectRevert(QanteraOracle.NoPublisher.selector);
        o.postRound(_root(e), e, uint64(block.timestamp + 60), 0, new bytes(2420));
    }

    function test_constructorRejectsBadLists() public {
        QanteraOracle.Asset[] memory empty = new QanteraOracle.Asset[](0);
        vm.expectRevert(QanteraOracle.BadAssetList.selector);
        new QanteraOracle(IQanteraKeyFactory(address(factory)), empty);
        QanteraOracle.Asset[] memory dup = new QanteraOracle.Asset[](2);
        dup[0] = QanteraOracle.Asset(address(1), address(0), "X");
        dup[1] = QanteraOracle.Asset(address(1), address(0), "Y");
        vm.expectRevert(QanteraOracle.BadAssetList.selector);
        new QanteraOracle(IQanteraKeyFactory(address(factory)), dup);
        vm.expectRevert(QanteraOracle.BadFactory.selector);
        new QanteraOracle(IQanteraKeyFactory(address(0xF00)), dup);
    }

    // ── rounds: accepted ──────────────────────────────────────────────────────

    function test_postRoundStoresPricesAndEmits() public {
        QanteraOracle.Entry[] memory e = _entries([uint64(366_11500000), 130_97000000, 346_45000000], T);
        uint64 vu = uint64(block.timestamp + 600);
        (bytes32 root, bytes memory sig) = _signedRound(SEED_A, e, vu, 0);
        vm.expectEmit(true, true, true, true);
        emit RoundPosted(1, root, address(this), vu, 0, 0, keccak256(pkA), e);
        uint64 id = oracle.postRound(root, e, vu, 0, sig);
        assertEq(id, 1);
        (uint256 p, uint256 at, uint256 rid) = oracle.latestPrice(tokens[0]);
        assertEq(p, 366_11500000);
        assertEq(at, T);
        assertEq(rid, 1);
        QanteraOracle.Round memory r = oracle.getRound(1);
        assertEq(r.root, root);
        assertEq(r.count, 3);
        assertEq(r.postedAt, block.timestamp);
        assertEq(oracle.lastPostedAt(), block.timestamp);
    }

    function test_anyRelayerMaySubmitASignedRound() public {
        QanteraOracle.Entry[] memory e = _entries([uint64(1e8), 2e8, 3e8], T);
        uint64 vu = uint64(block.timestamp + 600);
        (bytes32 root, bytes memory sig) = _signedRound(SEED_A, e, vu, 0);
        vm.prank(address(0xCAFE));
        oracle.postRound(root, e, vu, 0, sig);
        assertEq(oracle.latestRoundId(), 1);
    }

    function test_skippedAssetsAreRecorded() public {
        _post(SEED_A, [uint64(1e8), 0, 3e8], T, 0);
        assertEq(oracle.getRound(1).skippedMask, 2);
        (uint256 p,,) = oracle.latestPrice(tokens[1]);
        assertEq(p, 0);
    }

    function test_emptyRoundMarksEverythingSkipped() public {
        _post(SEED_A, [uint64(0), 0, 0], T, 0);
        QanteraOracle.Round memory r = oracle.getRound(1);
        assertEq(r.root, bytes32(0));
        assertEq(r.skippedMask, 7);
        assertEq(r.count, 0);
    }

    function test_marketClosedFlagStoredWithOldSourceTime() public {
        _post(SEED_A, [uint64(1e8), 2e8, 3e8], T, 0);
        vm.warp(block.timestamp + 6 hours);
        _post(SEED_A, [uint64(1e8), 2e8, 3e8], T, 1); // same source time: closed market, nothing pretends to be new
        assertEq(oracle.getRound(2).flags, 1);
        (, uint256 at, uint256 rid) = oracle.latestPrice(tokens[0]);
        assertEq(at, T);
        assertEq(rid, 2);
    }

    function test_priceAtProvesOlderRounds() public {
        QanteraOracle.Entry[] memory e = _entries([uint64(11e8), 22e8, 33e8], T);
        uint64 vu = uint64(block.timestamp + 600);
        (bytes32 root, bytes memory sig) = _signedRound(SEED_A, e, vu, 0);
        oracle.postRound(root, e, vu, 0, sig);
        _post(SEED_A, [uint64(12e8), 23e8, 34e8], T + 10, 0);
        bytes32[] memory leaves = new bytes32[](3);
        for (uint256 i; i < 3; ++i) leaves[i] = QanteraMerkle.leaf(e[i].asset, e[i].price, e[i].ts);
        for (uint256 i; i < 3; ++i) {
            bytes32[] memory proof = _proof(leaves, i);
            assertTrue(oracle.priceAt(1, e[i].asset, e[i].price, e[i].ts, proof));
            assertFalse(oracle.priceAt(1, e[i].asset, e[i].price + 1, e[i].ts, proof));
            assertFalse(oracle.priceAt(2, e[i].asset, e[i].price, e[i].ts, proof));
        }
        vm.expectRevert(QanteraOracle.UnknownRound.selector);
        oracle.priceAt(9, e[0].asset, 1, 1, new bytes32[](0));
    }

    function test_latestPriceNoOlderThan() public {
        _post(SEED_A, [uint64(1e8), 2e8, 3e8], T, 0);
        (uint256 p,) = oracle.latestPriceNoOlderThan(tokens[0], 1 hours);
        assertEq(p, 1e8);
        vm.warp(block.timestamp + 2 hours);
        vm.expectRevert(abi.encodeWithSelector(QanteraOracle.StalePrice.selector, uint256(T)));
        oracle.latestPriceNoOlderThan(tokens[0], 1 hours);
    }

    function test_latestPriceNoOlderThanRevertsWhenNeverPosted() public {
        vm.expectRevert(abi.encodeWithSelector(QanteraOracle.StalePrice.selector, uint256(0)));
        oracle.latestPriceNoOlderThan(tokens[1], 1 days);
    }

    // ── rounds: rejected ──────────────────────────────────────────────────────

    function test_rejectsSignatureFromAnotherKey() public {
        QanteraOracle.Entry[] memory e = _entries([uint64(1e8), 2e8, 3e8], T);
        uint64 vu = uint64(block.timestamp + 600);
        (bytes32 root, bytes memory sig) = _signedRound(SEED_B, e, vu, 0);
        vm.expectRevert(QanteraOracle.BadSignature.selector);
        oracle.postRound(root, e, vu, 0, sig);
    }

    function test_rejectsForgedPriceWithRecomputedRoot() public {
        QanteraOracle.Entry[] memory e = _entries([uint64(366e8), 2e8, 3e8], T);
        uint64 vu = uint64(block.timestamp + 600);
        (, bytes memory sig) = _signedRound(SEED_A, e, vu, 0);
        e[0].price = 1e8; // "TSLA = $1"
        bytes32 forgedRoot = _root(e);
        vm.expectRevert(QanteraOracle.BadSignature.selector);
        oracle.postRound(forgedRoot, e, vu, 0, sig);
    }

    function test_rejectsRootThatDoesNotMatchEntries() public {
        QanteraOracle.Entry[] memory e = _entries([uint64(366e8), 2e8, 3e8], T);
        uint64 vu = uint64(block.timestamp + 600);
        (bytes32 root, bytes memory sig) = _signedRound(SEED_A, e, vu, 0);
        e[0].price = 1e8;
        vm.expectRevert(abi.encodeWithSelector(QanteraOracle.RootMismatch.selector, _root(e)));
        oracle.postRound(root, e, vu, 0, sig);
    }

    function test_rejectsOtherChainId() public {
        QanteraOracle.Entry[] memory e = _entries([uint64(1e8), 2e8, 3e8], T);
        uint64 vu = uint64(block.timestamp + 600);
        (bytes32 root, bytes memory sig) = _signedRound(SEED_A, e, vu, 0);
        vm.chainId(1);
        vm.expectRevert(QanteraOracle.BadSignature.selector);
        oracle.postRound(root, e, vu, 0, sig);
    }

    function test_rejectsSignatureForAnotherOracle() public {
        QanteraOracle o2 = _fresh();
        vm.prank(deployer);
        o2.registerPublisher(pkA);
        QanteraOracle.Entry[] memory e = _entries([uint64(1e8), 0, 0], T); // valid for both oracles' asset lists
        uint64 vu = uint64(block.timestamp + 600);
        (bytes32 root, bytes memory sig) = _signedRound(SEED_A, e, vu, 0); // signed for `oracle`
        vm.expectRevert(QanteraOracle.BadSignature.selector);
        o2.postRound(root, e, vu, 0, sig);
    }

    function test_rejectsReplayOfAPostedRound() public {
        QanteraOracle.Entry[] memory e = _entries([uint64(1e8), 2e8, 3e8], T);
        uint64 vu = uint64(block.timestamp + 600);
        (bytes32 root, bytes memory sig) = _signedRound(SEED_A, e, vu, 0);
        oracle.postRound(root, e, vu, 0, sig);
        vm.expectRevert(QanteraOracle.BadSignature.selector); // would be round 2, the signature names round 1
        oracle.postRound(root, e, vu, 0, sig);
    }

    function test_rejectsExpiredAndOverlongValidity() public {
        QanteraOracle.Entry[] memory e = _entries([uint64(1e8), 2e8, 3e8], T);
        uint64 vu = uint64(block.timestamp + 600);
        (bytes32 root, bytes memory sig) = _signedRound(SEED_A, e, vu, 0);
        vm.warp(vu + 1);
        vm.expectRevert(QanteraOracle.RoundExpired.selector);
        oracle.postRound(root, e, vu, 0, sig);
        uint64 far = uint64(block.timestamp + 1 hours + 1);
        vm.expectRevert(QanteraOracle.ValidityTooLong.selector);
        oracle.postRound(root, e, far, 0, sig);
    }

    function test_rejectsFlippedMarketClosedFlag() public {
        QanteraOracle.Entry[] memory e = _entries([uint64(1e8), 2e8, 3e8], T);
        uint64 vu = uint64(block.timestamp + 600);
        (bytes32 root, bytes memory sig) = _signedRound(SEED_A, e, vu, 0);
        vm.expectRevert(QanteraOracle.BadSignature.selector);
        oracle.postRound(root, e, vu, 1, sig);
        vm.expectRevert(QanteraOracle.BadFlags.selector);
        oracle.postRound(root, e, vu, 2, sig);
    }

    function test_rejectsMalformedEntries() public {
        uint64 vu = uint64(block.timestamp + 600);
        bytes memory sig = new bytes(2420);
        QanteraOracle.Entry[] memory e = _entries([uint64(1e8), 2e8, 3e8], T);
        // not ascending
        (e[0], e[1]) = (e[1], e[0]);
        vm.expectRevert(abi.encodeWithSelector(QanteraOracle.NotAscending.selector, e[1].asset));
        oracle.postRound(bytes32(0), e, vu, 0, sig);
        // unknown asset
        e = _entries([uint64(1e8), 0, 0], T);
        e[0].asset = address(0x9999);
        vm.expectRevert(abi.encodeWithSelector(QanteraOracle.UnknownAsset.selector, address(0x9999)));
        oracle.postRound(bytes32(0), e, vu, 0, sig);
        // zero price
        e = _entries([uint64(1e8), 0, 0], T);
        e[0].price = 0;
        vm.expectRevert(abi.encodeWithSelector(QanteraOracle.ZeroPrice.selector, tokens[0]));
        oracle.postRound(bytes32(0), e, vu, 0, sig);
        // future source time
        e = _entries([uint64(1e8), 0, 0], uint64(block.timestamp + 6 minutes));
        vm.expectRevert(abi.encodeWithSelector(QanteraOracle.BadTimestamp.selector, tokens[0]));
        oracle.postRound(bytes32(0), e, vu, 0, sig);
        // too many
        QanteraOracle.Entry[] memory big = new QanteraOracle.Entry[](4);
        vm.expectRevert(QanteraOracle.TooManyEntries.selector);
        oracle.postRound(bytes32(0), big, vu, 0, sig);
    }

    function test_rejectsPriceOlderThanStored() public {
        _post(SEED_A, [uint64(1e8), 2e8, 3e8], T, 0);
        QanteraOracle.Entry[] memory e = _entries([uint64(1e8), 0, 0], T - 1);
        uint64 vu = uint64(block.timestamp + 600);
        vm.expectRevert(abi.encodeWithSelector(QanteraOracle.OlderThanStored.selector, tokens[0]));
        oracle.postRound(_root(e), e, vu, 0, new bytes(2420));
    }

    function test_rejectsWrongLengthSignatureCheaply() public {
        QanteraOracle.Entry[] memory e = _entries([uint64(1e8), 2e8, 3e8], T);
        uint64 vu = uint64(block.timestamp + 600);
        vm.expectRevert(QanteraOracle.BadSignature.selector);
        oracle.postRound(_root(e), e, vu, 0, hex"00");
    }

    function testFuzz_randomSignatureNeverAccepted(bytes32 a, bytes32 b, uint16 at) public {
        QanteraOracle.Entry[] memory e = _entries([uint64(1e8), 2e8, 3e8], T);
        uint64 vu = uint64(block.timestamp + 600);
        (bytes32 root, bytes memory sig) = _signedRound(SEED_A, e, vu, 0);
        uint256 i = uint256(at) % (sig.length - 32);
        bytes32 x = a ^ b;
        vm.assume(x != bytes32(0));
        for (uint256 k; k < 32; ++k) sig[i + k] = sig[i + k] ^ x[k];
        vm.expectRevert(QanteraOracle.BadSignature.selector);
        oracle.postRound(root, e, vu, 0, sig);
    }

    // ── comparison with Chainlink ────────────────────────────────────────────

    function test_compareWithChainlink() public {
        _post(SEED_A, [uint64(101e8), 2e8, 3e8], T, 0); // feed 0 says 100
        (uint256 q,, int256 cl,, int256 bps) = oracle.compareWithChainlink(tokens[0]);
        assertEq(q, 101e8);
        assertEq(cl, 100e8);
        assertEq(bps, 100);
        feeds[1].set(int256(200e8), block.timestamp);
        (,,,, bps) = oracle.compareWithChainlink(tokens[1]);
        assertEq(bps, -9900); // (2 - 200) / 200
    }

    function test_compareScalesEighteenDecimalFeeds() public {
        MockFeed f18 = new MockFeed(18, 250e18, block.timestamp);
        QanteraOracle.Asset[] memory list = new QanteraOracle.Asset[](1);
        list[0] = QanteraOracle.Asset(address(0x2000), address(f18), "X");
        QanteraOracle o = new QanteraOracle(IQanteraKeyFactory(address(factory)), list);
        (,, int256 cl,, int256 bps) = o.compareWithChainlink(address(0x2000));
        assertEq(cl, 250e8);
        assertEq(bps, 0); // no Qantera price yet
    }

    function test_compareToleratesBrokenFeed() public {
        QanteraOracle.Asset[] memory list = new QanteraOracle.Asset[](1);
        list[0] = QanteraOracle.Asset(address(0x2000), address(this), "X");
        QanteraOracle o = new QanteraOracle(IQanteraKeyFactory(address(factory)), list);
        (,, int256 cl,,) = o.compareWithChainlink(address(0x2000));
        assertEq(cl, 0);
    }

    // ── key rotation ─────────────────────────────────────────────────────────

    function test_rotationFullPath() public {
        bytes memory sig = _sign(SEED_A, oracle.rotateDigest(keccak256(pkB), oracle.rotationNonce()));
        oracle.proposeKeyRotation(pkB, sig);
        (bytes32 nk, uint64 due,) = oracle.pendingRotation();
        assertEq(nk, keccak256(pkB));
        assertEq(due, block.timestamp + 48 hours);
        // current key keeps publishing during the delay
        _post(SEED_A, [uint64(1e8), 2e8, 3e8], T, 0);
        vm.expectRevert(abi.encodeWithSelector(QanteraOracle.RotationNotDue.selector, due));
        oracle.executeKeyRotation();
        vm.warp(due);
        vm.prank(address(0xABC)); // anyone
        oracle.executeKeyRotation();
        assertEq(oracle.publisherKeyHash(), keccak256(pkB));
        // old key is now powerless, new key works
        QanteraOracle.Entry[] memory e = _entries([uint64(1e8), 2e8, 3e8], T + 1);
        uint64 vu = uint64(block.timestamp + 600);
        (bytes32 root, bytes memory oldSig) = _signedRound(SEED_A, e, vu, 0);
        vm.expectRevert(QanteraOracle.BadSignature.selector);
        oracle.postRound(root, e, vu, 0, oldSig);
        _post(SEED_B, [uint64(1e8), 2e8, 3e8], T + 1, 0);
        assertEq(oracle.latestRoundId(), 2);
    }

    function test_rotationNeedsCurrentKeySignature() public {
        bytes memory sig = _sign(SEED_B, oracle.rotateDigest(keccak256(pkB), oracle.rotationNonce()));
        vm.expectRevert(QanteraOracle.BadSignature.selector);
        oracle.proposeKeyRotation(pkB, sig);
    }

    function test_rotationNeedsPrecomputedNewKey() public {
        vm.expectRevert(QanteraOracle.KeyNotPrecomputed.selector);
        oracle.proposeKeyRotation(pkC, new bytes(2420));
    }

    function test_rotationToSameKeyRejected() public {
        vm.expectRevert(QanteraOracle.SameKey.selector);
        oracle.proposeKeyRotation(pkA, new bytes(2420));
    }

    function test_cancelAndReplayProtection() public {
        uint64 n1 = oracle.rotationNonce();
        bytes memory sig = _sign(SEED_A, oracle.rotateDigest(keccak256(pkB), n1));
        oracle.proposeKeyRotation(pkB, sig);
        vm.expectRevert(QanteraOracle.RotationPending.selector);
        oracle.proposeKeyRotation(pkB, sig);
        // cancel signed by the wrong key fails
        bytes memory badCancel = _sign(SEED_B, oracle.cancelDigest(keccak256(pkB), n1));
        vm.expectRevert(QanteraOracle.BadSignature.selector);
        oracle.cancelKeyRotation(badCancel);
        oracle.cancelKeyRotation(_sign(SEED_A, oracle.cancelDigest(keccak256(pkB), n1)));
        (bytes32 nk,,) = oracle.pendingRotation();
        assertEq(nk, bytes32(0));
        // the old proposal signature cannot be replayed (nonce moved on)
        vm.expectRevert(QanteraOracle.BadSignature.selector);
        oracle.proposeKeyRotation(pkB, sig);
        vm.expectRevert(QanteraOracle.NoRotationPending.selector);
        oracle.executeKeyRotation();
        vm.expectRevert(QanteraOracle.NoRotationPending.selector);
        oracle.cancelKeyRotation(sig);
    }

    function test_deployerCannotWriteAnything() public {
        vm.startPrank(deployer);
        vm.expectRevert(QanteraOracle.AlreadyRegistered.selector);
        oracle.registerPublisher(pkB);
        QanteraOracle.Entry[] memory e = _entries([uint64(1e8), 2e8, 3e8], T);
        uint64 vu = uint64(block.timestamp + 600);
        bytes32 root = _root(e);
        vm.expectRevert(QanteraOracle.BadSignature.selector);
        oracle.postRound(root, e, vu, 0, new bytes(2420));
        vm.stopPrank();
    }

    // ── gas (execution, measured here; real tx gas comes from the chain) ──────

    function test_gas_postRoundTenAssets() public {
        QanteraOracle.Asset[] memory list = new QanteraOracle.Asset[](10);
        for (uint256 i; i < 10; ++i) list[i] = QanteraOracle.Asset(address(uint160(0x3000 + i)), address(0), bytes32(i + 1));
        vm.prank(deployer);
        QanteraOracle o = new QanteraOracle(IQanteraKeyFactory(address(factory)), list);
        vm.prank(deployer);
        o.registerPublisher(pkA);
        QanteraOracle.Entry[] memory e = new QanteraOracle.Entry[](10);
        for (uint256 i; i < 10; ++i) e[i] = QanteraOracle.Entry(list[i].token, uint64(100e8 + i), T);
        uint64 vu = uint64(block.timestamp + 600);
        bytes32 root = _root(e);
        bytes memory sig = _sign(SEED_A, o.roundDigest(1, root, vu, 0));
        uint256 g = gasleft();
        o.postRound(root, e, vu, 0, sig);
        emit log_named_uint("postRound, 10 assets, first round (execution gas)", g - gasleft());
        e = new QanteraOracle.Entry[](10);
        for (uint256 i; i < 10; ++i) e[i] = QanteraOracle.Entry(list[i].token, uint64(101e8 + i), T + 60);
        root = _root(e);
        sig = _sign(SEED_A, o.roundDigest(2, root, vu, 0));
        g = gasleft();
        o.postRound(root, e, vu, 0, sig);
        emit log_named_uint("postRound, 10 assets, later round (execution gas)", g - gasleft());
    }

    function _fresh() internal returns (QanteraOracle o) {
        QanteraOracle.Asset[] memory list = new QanteraOracle.Asset[](1);
        list[0] = QanteraOracle.Asset(tokens[0], address(feeds[0]), "TSLA");
        vm.prank(deployer);
        o = new QanteraOracle(IQanteraKeyFactory(address(factory)), list);
    }
}
