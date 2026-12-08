// SPDX-License-Identifier: MIT
pragma solidity 0.8.37;

import {ParamSet, ML_DSA_44} from "mldsa-solidity/IMLDSAVerifier.sol";
import {QanteraMerkle} from "./QanteraMerkle.sol";

/// @notice The two calls QanteraOracle makes into MLDSAKeyFactory (skalenetwork/mldsa-solidity, MIT).
interface IQanteraKeyFactory {
    function isRegistered(ParamSet set, bytes32 pkHash) external view returns (bool);
    function verify(ParamSet set, bytes32 pkHash, bytes calldata message, bytes calldata signature)
        external
        view
        returns (bool);
}

/// @notice Chainlink AggregatorV3 subset read for the side-by-side comparison.
interface IQanteraChainlinkFeed {
    function decimals() external view returns (uint8);
    function latestRoundData() external view returns (uint80, int256, uint256, uint256, uint80);
}

/// @title QanteraOracle
/// @notice Stock token prices for Robinhood Chain, posted in signed rounds. A round is accepted only if its ML-DSA-44
///         signature (FIPS 204, pure, empty context) verifies on-chain against the one registered publisher key. The
///         address that sends the transaction does not matter: the signature is the only write authority.
///
///         Powers, stated in full:
///         - DEPLOYER: may call registerPublisher exactly once, before any round. Nothing else, ever.
///         - The registered ML-DSA key: signs rounds; signs a key rotation proposal; signs the cancel of a pending one.
///         - Anyone: relays a signed round or proposal; executes a rotation after its 48 h public delay; reads everything.
///         There is no owner, no pause, no upgrade, no way to edit or delete a stored price.
contract QanteraOracle {
    struct Asset {
        address token; //          the official Robinhood stock token on chain 4663
        address chainlinkFeed; //  its Chainlink USD feed on the same chain (for comparison only)
        bytes32 symbol;
    }

    struct Entry {
        address asset; //  stock token address; entries strictly ascending by address
        uint64 price; //   USD, 8 decimals
        uint64 ts; //      time of the price at its sources (not the posting time)
    }

    struct Latest {
        uint64 price;
        uint64 updatedAt;
        uint64 roundId;
    }

    struct Round {
        bytes32 root;
        uint64 postedAt;
        uint64 validUntil;
        uint8 flags;
        uint8 count;
        uint16 skippedMask;
    }

    struct Rotation {
        bytes32 newKeyHash;
        uint64 executeAfter;
        uint64 nonce;
    }

    uint8 public constant FLAG_MARKET_CLOSED = 1;
    uint256 public constant MAX_ASSETS = 16;
    uint256 public constant MAX_VALIDITY = 1 hours;
    uint256 public constant MAX_FUTURE_SKEW = 5 minutes;
    uint256 public constant ROTATION_DELAY = 48 hours;

    bytes32 public constant ROUND_TYPEHASH = keccak256("QanteraRound(uint256 chainId,address oracle,uint64 roundId,bytes32 root,uint64 validUntil,uint8 flags)");
    bytes32 public constant ROTATE_TYPEHASH = keccak256("QanteraRotate(uint256 chainId,address oracle,bytes32 currentKeyHash,bytes32 newKeyHash,uint64 nonce)");
    bytes32 public constant CANCEL_TYPEHASH = keccak256("QanteraCancel(uint256 chainId,address oracle,bytes32 currentKeyHash,bytes32 newKeyHash,uint64 nonce)");

    IQanteraKeyFactory public immutable KEY_FACTORY;
    address public immutable DEPLOYER;

    bytes32 public publisherKeyHash;
    uint64 public latestRoundId;
    uint64 public lastPostedAt;
    uint64 public rotationNonce;
    Rotation public pendingRotation;

    Asset[] private _assets;
    mapping(address => uint256) private _indexPlusOne;
    mapping(address => Latest) private _latest;
    mapping(uint256 => Round) private _rounds;

    event PublisherRegistered(bytes32 indexed keyHash, bytes publicKey);
    event RoundPosted(
        uint64 indexed roundId,
        bytes32 indexed root,
        address indexed relayer,
        uint64 validUntil,
        uint8 flags,
        uint16 skippedMask,
        bytes32 keyHash,
        Entry[] entries
    );
    event KeyRotationProposed(bytes32 indexed currentKeyHash, bytes32 indexed newKeyHash, uint64 executeAfter, uint64 nonce, bytes newPublicKey);
    event KeyRotationCancelled(bytes32 indexed currentKeyHash, bytes32 indexed newKeyHash, uint64 nonce);
    event KeyRotated(bytes32 indexed oldKeyHash, bytes32 indexed newKeyHash, uint64 nonce);

    error NotDeployer();
    error AlreadyRegistered();
    error NoPublisher();
    error KeyNotPrecomputed();
    error BadPublicKey();
    error BadSignature();
    error RoundExpired();
    error ValidityTooLong();
    error BadFlags();
    error TooManyEntries();
    error UnknownAsset(address asset);
    error NotAscending(address asset);
    error ZeroPrice(address asset);
    error BadTimestamp(address asset);
    error OlderThanStored(address asset);
    error RootMismatch(bytes32 computed);
    error RotationPending();
    error NoRotationPending();
    error RotationNotDue(uint64 executeAfter);
    error SameKey();
    error BadAssetList();
    error BadFactory();
    error UnknownRound();
    error StalePrice(uint256 updatedAt);

    constructor(IQanteraKeyFactory keyFactory, Asset[] memory assets_) {
        if (address(keyFactory).code.length == 0) revert BadFactory();
        if (assets_.length == 0 || assets_.length > MAX_ASSETS) revert BadAssetList();
        KEY_FACTORY = keyFactory;
        DEPLOYER = msg.sender;
        for (uint256 i; i < assets_.length; ++i) {
            Asset memory a = assets_[i];
            if (a.token == address(0) || a.symbol == bytes32(0) || _indexPlusOne[a.token] != 0) revert BadAssetList();
            _assets.push(a);
            _indexPlusOne[a.token] = i + 1;
        }
    }

    // ── Publisher key ────────────────────────────────────────────────────────────────────────────────────────────

    /// @notice One-time registration of the publisher's ML-DSA-44 public key (1312 bytes). The key must already be
    ///         precomputed in the factory (registerA + registerT, permissionless), so every later check takes the
    ///         fast path. After this call the deployer has no power left.
    function registerPublisher(bytes calldata publicKey) external {
        if (msg.sender != DEPLOYER) revert NotDeployer();
        if (publisherKeyHash != bytes32(0) || rotationNonce != 0) revert AlreadyRegistered();
        bytes32 h = _checkKey(publicKey);
        publisherKeyHash = h;
        rotationNonce = 1; // also marks "registered once": the deployer path can never run again
        emit PublisherRegistered(h, publicKey);
    }

    /// @notice Starts a rotation to `newPublicKey`, authorised by the CURRENT key. It takes effect only after a public
    ///         48 h delay, during which the current key keeps publishing and may cancel it.
    function proposeKeyRotation(bytes calldata newPublicKey, bytes calldata signature) external {
        bytes32 current = publisherKeyHash;
        if (current == bytes32(0)) revert NoPublisher();
        if (pendingRotation.newKeyHash != bytes32(0)) revert RotationPending();
        bytes32 next = _checkKey(newPublicKey);
        if (next == current) revert SameKey();
        uint64 nonce = rotationNonce;
        if (!_verify(current, rotateDigest(next, nonce), signature)) revert BadSignature();
        uint64 due = uint64(block.timestamp + ROTATION_DELAY);
        pendingRotation = Rotation(next, due, nonce);
        rotationNonce = nonce + 1;
        emit KeyRotationProposed(current, next, due, nonce, newPublicKey);
    }

    /// @notice Cancels the pending rotation, authorised by the current key.
    function cancelKeyRotation(bytes calldata signature) external {
        Rotation memory r = pendingRotation;
        if (r.newKeyHash == bytes32(0)) revert NoRotationPending();
        bytes32 current = publisherKeyHash;
        if (!_verify(current, cancelDigest(r.newKeyHash, r.nonce), signature)) revert BadSignature();
        delete pendingRotation;
        emit KeyRotationCancelled(current, r.newKeyHash, r.nonce);
    }

    /// @notice Anyone may complete a rotation once its delay has passed.
    function executeKeyRotation() external {
        Rotation memory r = pendingRotation;
        if (r.newKeyHash == bytes32(0)) revert NoRotationPending();
        if (block.timestamp < r.executeAfter) revert RotationNotDue(r.executeAfter);
        if (!KEY_FACTORY.isRegistered(ML_DSA_44, r.newKeyHash)) revert KeyNotPrecomputed();
        bytes32 old = publisherKeyHash;
        publisherKeyHash = r.newKeyHash;
        delete pendingRotation;
        emit KeyRotated(old, r.newKeyHash, r.nonce);
    }

    // ── Rounds ───────────────────────────────────────────────────────────────────────────────────────────────────

    /// @notice Posts round `latestRoundId + 1`. Entries must be strictly ascending by asset, each a listed asset with a
    ///         non-zero price and a source time no later than now + 5 min and no older than the stored one. Assets not
    ///         in the round are recorded as skipped (the publisher had fewer than two agreeing sources). A round with no
    ///         entries is allowed: it records that every asset was skipped. `root` must equal the tree of `entries`.
    function postRound(bytes32 root, Entry[] calldata entries, uint64 validUntil, uint8 flags, bytes calldata signature)
        external
        returns (uint64 roundId)
    {
        bytes32 keyHash = publisherKeyHash;
        if (keyHash == bytes32(0)) revert NoPublisher();
        if (block.timestamp > validUntil) revert RoundExpired();
        if (validUntil > block.timestamp + MAX_VALIDITY) revert ValidityTooLong();
        if (flags & ~FLAG_MARKET_CLOSED != 0) revert BadFlags();
        uint256 n = entries.length;
        if (n > _assets.length) revert TooManyEntries();

        bytes32[] memory leaves = new bytes32[](n);
        uint256 included;
        address prev;
        for (uint256 i; i < n; ++i) {
            Entry calldata e = entries[i];
            if (e.asset <= prev) revert NotAscending(e.asset);
            prev = e.asset;
            uint256 idx = _indexPlusOne[e.asset];
            if (idx == 0) revert UnknownAsset(e.asset);
            if (e.price == 0) revert ZeroPrice(e.asset);
            if (e.ts == 0 || e.ts > block.timestamp + MAX_FUTURE_SKEW) revert BadTimestamp(e.asset);
            if (e.ts < _latest[e.asset].updatedAt) revert OlderThanStored(e.asset);
            included |= 1 << (idx - 1);
            leaves[i] = QanteraMerkle.leaf(e.asset, e.price, e.ts);
        }
        bytes32 computed = QanteraMerkle.root(leaves);
        if (computed != root) revert RootMismatch(computed);

        roundId = latestRoundId + 1;
        if (!_verify(keyHash, roundDigest(roundId, root, validUntil, flags), signature)) revert BadSignature();

        uint16 skipped = uint16(((1 << _assets.length) - 1) & ~included);
        for (uint256 i; i < n; ++i) {
            Entry calldata e = entries[i];
            _latest[e.asset] = Latest(e.price, e.ts, roundId);
        }
        _rounds[roundId] = Round(root, uint64(block.timestamp), validUntil, flags, uint8(n), skipped);
        latestRoundId = roundId;
        lastPostedAt = uint64(block.timestamp);
        emit RoundPosted(roundId, root, msg.sender, validUntil, flags, skipped, keyHash, entries);
    }

    // ── Digests (what the publisher key signs, as a 32-byte message) ────────────────────────────────────────────

    function roundDigest(uint64 roundId, bytes32 root, uint64 validUntil, uint8 flags) public view returns (bytes32) {
        return keccak256(abi.encode(ROUND_TYPEHASH, block.chainid, address(this), roundId, root, validUntil, flags));
    }

    function rotateDigest(bytes32 newKeyHash, uint64 nonce) public view returns (bytes32) {
        return keccak256(abi.encode(ROTATE_TYPEHASH, block.chainid, address(this), publisherKeyHash, newKeyHash, nonce));
    }

    function cancelDigest(bytes32 newKeyHash, uint64 nonce) public view returns (bytes32) {
        return keccak256(abi.encode(CANCEL_TYPEHASH, block.chainid, address(this), publisherKeyHash, newKeyHash, nonce));
    }

    // ── Reads ────────────────────────────────────────────────────────────────────────────────────────────────────

    /// @notice Latest stored price of `asset`: (price with 8 decimals, source time, round). Zeros if never posted.
    function latestPrice(address asset) external view returns (uint256 price, uint256 updatedAt, uint256 roundId) {
        if (_indexPlusOne[asset] == 0) revert UnknownAsset(asset);
        Latest memory l = _latest[asset];
        return (l.price, l.updatedAt, l.roundId);
    }

    /// @notice Like latestPrice but reverts when the price is missing or older than `maxAge` seconds.
    function latestPriceNoOlderThan(address asset, uint256 maxAge) external view returns (uint256 price, uint256 updatedAt) {
        if (_indexPlusOne[asset] == 0) revert UnknownAsset(asset);
        Latest memory l = _latest[asset];
        if (l.updatedAt == 0 || block.timestamp > uint256(l.updatedAt) + maxAge) revert StalePrice(l.updatedAt);
        return (l.price, l.updatedAt);
    }

    /// @notice True iff (asset, price, ts) is a leaf of round `roundId` (for prices older than the latest one).
    function priceAt(uint64 roundId, address asset, uint64 price, uint64 ts, bytes32[] calldata proof)
        external
        view
        returns (bool)
    {
        Round memory r = _rounds[roundId];
        if (r.postedAt == 0) revert UnknownRound();
        return QanteraMerkle.verify(proof, r.root, QanteraMerkle.leaf(asset, price, ts));
    }

    function getRound(uint64 roundId) external view returns (Round memory) {
        return _rounds[roundId];
    }

    function assetCount() external view returns (uint256) {
        return _assets.length;
    }

    function assets() external view returns (Asset[] memory) {
        return _assets;
    }

    /// @notice The stored Qantera price next to the Chainlink feed of the same asset, read in one call. The difference
    ///         is (qantera - chainlink) / chainlink in basis points, both scaled to 8 decimals; 0 when either is missing.
    function compareWithChainlink(address asset)
        external
        view
        returns (uint256 qPrice, uint256 qUpdatedAt, int256 clPrice, uint256 clUpdatedAt, int256 diffBps)
    {
        uint256 idx = _indexPlusOne[asset];
        if (idx == 0) revert UnknownAsset(asset);
        Latest memory l = _latest[asset];
        (qPrice, qUpdatedAt) = (l.price, l.updatedAt);
        address feed = _assets[idx - 1].chainlinkFeed;
        if (feed.code.length == 0) return (qPrice, qUpdatedAt, 0, 0, 0);
        try IQanteraChainlinkFeed(feed).decimals() returns (uint8 dec) {
            try IQanteraChainlinkFeed(feed).latestRoundData() returns (uint80, int256 answer, uint256, uint256 updatedAt, uint80) {
                if (dec > 8) answer = answer / int256(10 ** (dec - 8));
                else if (dec < 8) answer = answer * int256(10 ** (8 - dec));
                (clPrice, clUpdatedAt) = (answer, updatedAt);
            } catch {}
        } catch {}
        if (qPrice != 0 && clPrice > 0) diffBps = ((int256(qPrice) - clPrice) * 10_000) / clPrice;
    }

    // ── Internals ────────────────────────────────────────────────────────────────────────────────────────────────

    function _checkKey(bytes calldata publicKey) private view returns (bytes32 h) {
        if (publicKey.length != 1312) revert BadPublicKey();
        h = keccak256(publicKey);
        if (!KEY_FACTORY.isRegistered(ML_DSA_44, h)) revert KeyNotPrecomputed();
    }

    function _verify(bytes32 keyHash, bytes32 digest, bytes calldata signature) private view returns (bool) {
        if (signature.length != 2420) return false;
        return KEY_FACTORY.verify(ML_DSA_44, keyHash, abi.encodePacked(digest), signature);
    }
}
