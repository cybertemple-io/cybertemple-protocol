// SPDX-License-Identifier: MIT
/*
  01000011 01111001 01100010 01100101 01110010 01010100 01100101 01101101 01110000 01101100 01100101
 |   ██████╗██╗   ██╗██████╗ ███████╗██████╗ ████████╗███████╗███╗   ███╗██████╗ ██╗     ███████╗  |
 |  ██╔════╝╚██╗ ██╔╝██╔══██╗██╔════╝██╔══██╗╚══██╔══╝██╔════╝████╗ ████║██╔══██╗██║     ██╔════╝  |
 |  ██║      ╚████╔╝ ██████╔╝█████╗  ██████╔╝   ██║   █████╗  ██╔████╔██║██████╔╝██║     █████╗    |
 |  ██║       ╚██╔╝  ██╔══██╗██╔══╝  ██╔══██╗   ██║   ██╔══╝  ██║╚██╔╝██║██╔═══╝ ██║     ██╔══╝    |
 |  ╚██████╗   ██║   ██████╔╝███████╗██║  ██║   ██║   ███████╗██║ ╚═╝ ██║██║     ███████╗███████╗  |
 |   ╚═════╝   ╚═╝   ╚═════╝ ╚══════╝╚═╝  ╚═╝   ╚═╝   ╚══════╝╚═╝     ╚═╝╚═╝     ╚══════╝╚══════╝  |
  01000011 01111001 01100010 01100101 01110010 01010100 01100101 01101101 01110000 01101100 01100101
*/
pragma solidity ^0.8.34;

import "@openzeppelin/contracts/security/ReentrancyGuard.sol";
import "@openzeppelin/contracts/security/Pausable.sol";
import "@openzeppelin/contracts/utils/cryptography/MerkleProof.sol";
import "./contracts/interfaces/VRFConsumerBaseV2Plus.sol";
import "./contracts/interfaces/VRFV2PlusClient.sol";
import "./contracts/interfaces/ILayerZeroEndpointV2.sol";

contract CyberTempleDonations is
    VRFConsumerBaseV2Plus,
    ReentrancyGuard,
    Pausable
{
    // =========================================================================
    // Constants
    // =========================================================================

    uint256 public constant TOTAL_MONKS = 10000;
    uint256 public constant BASIS_POINTS = 10000;
    uint256 public constant MAX_MONK_ID = TOTAL_MONKS;

    uint256 public constant TIMELOCK_DELAY = 5 minutes;
    uint256 public constant PROPOSAL_EXPIRY = 7 days;
    uint256 public constant EXECUTION_WINDOW = 72 hours;

    uint256 public constant MAX_CLAIM_WINDOW = 365 days;

    // Multisig may abort a round stuck in SELECTION_PENDING after this duration.
    uint256 public constant VRF_ABORT_TIMEOUT = 3 hours;

    // Single-signer fast-path abort (no timelock). Longer window limits blast radius.
    uint256 public constant SIGNER_ABORT_TIMEOUT = 6 hours;

    uint256 public constant MAX_DONATION_UNIT = 1 ether;

    uint256 public constant MAX_BATCH_SIZE = 100;

    uint8 private constant OWNER_SYNC_REJECT_SRC_ADDR_MISMATCH = 1;
    uint8 private constant OWNER_SYNC_REJECT_TOKEN_OUT_OF_RANGE = 2;
    uint8 private constant OWNER_SYNC_REJECT_STALE_OWNER_SYNC = 3;
    uint8 private constant OWNER_SYNC_REJECT_INVALID_ROUND = 4;
    uint8 private constant OWNER_SYNC_REJECT_NOT_AWAITING_OWNER = 5;
    uint8 private constant OWNER_SYNC_REJECT_WRONG_SELECTED_TOKEN = 6;

    uint8 private constant CONFIG_DONATION_UNIT = 1;
    uint8 private constant CONFIG_MIN_DONATION_UNITS = 2;
    uint8 private constant CONFIG_SUPPORT_CLAIM_WINDOW = 3;
    uint8 private constant CONFIG_OWNER_CLAIM_WINDOW = 4;
    uint8 private constant CONFIG_SUPPORT_BP = 5;
    uint8 private constant CONFIG_NFT_OWNER_BP = 6;
    uint8 private constant CONFIG_VRF_NATIVE_PAYMENT = 7;

    // =========================================================================
    // Types
    // =========================================================================

    enum RoundState {
        DONATING, // accepting donations
        SELECTION_PENDING, // VRF request in flight
        AWAITING_OWNER_SYNC, // support closed; owner pool waiting for sync/fallback
        OWNER_SYNCED, // transient; immediately transitions to SUPPORT_CLAIM_PERIOD
        SUPPORT_CLAIM_PERIOD, // supporters may claim; owner pool may still be pending
        FINALIZED, // all claims settled; round closed
        ABORTED // VRF permanently unavailable; donors may self-refund
    }

    struct RoundData {
        // ── Packed slot ──
        RoundState state;
        address nftOwnerAddress; // confirmed NFT owner (or devAddress on fallback)
        bool nftOwnerSynced; // true once owner address is confirmed
        bool supportClaimFinalized; // true once reservedSupportPool reaches zero
        bool requestActive; // true while a VRF request is outstanding
        // ── uint256 fields ──
        uint256 startTime;
        uint256 totalDonations; // total ETH received (including carry-over)
        uint256 totalUnits; // donation units across all monks this round
        uint256 selectedCount; // monks with at least one donation unit
        uint256 selectedMonk; // monk ID selected by VRF
        uint256 supporterPool; // gross supporter share (supportBp of totalDonations)
        uint256 nftOwnerPool; // gross NFT owner share (nftOwnerBp of totalDonations)
        uint256 devPool; // gross dev share (remainder after supporter + nft)
        uint256 reservedSupportPool; // supporter share not yet credited to withdrawable[]
        uint256 reservedNftOwnerPool; // NFT owner share not yet credited to withdrawable[]
        uint256 supportClaimDeadline; // timestamp after which unclaimed funds may be swept
        uint256 nftOwnerClaimDeadline; // timestamp after which nftOwnerFallback may be called
        uint256 lastRequestId; // most recent VRF request ID for this round
        uint256 carryOverApplied; // carry-over ETH folded in at round start
        uint256 snapshotDonationUnit; // donationUnit at VRF trigger time
        uint256 vrfRequestedAt; // timestamp when VRF was first requested this round
        uint256 snapshotSupportClaimWindow; // supporterClaimWindow locked at VRF trigger time
        uint256 snapshotOwnerClaimWindow; // ownerClaimWindow locked at VRF trigger time
        uint256 snapshotSupportBp; // supportBp locked at VRF trigger time
        uint256 snapshotNftOwnerBp; // nftOwnerBp locked at VRF trigger time
        uint256 selectedMonkTotalUnits; // monkUnits snapshot for claim denominator
    }

    enum ProposalState {
        Pending, // confirmed but not yet queued
        Queued, // timelock running — cannot yet be finalised
        ReadyToExecute, // timelock elapsed; finaliseProposal() will succeed
        Executed, // finalised successfully
        Cancelled, // cancelled before finalisation
        Expired // passed without finalisation or explicit cancellation
    }

    struct Proposal {
        address proposer;
        bytes data; // ABI-encoded call to route through onlyMultisig
        uint256 createdAt; // timestamp of proposeAction()
        uint256 confirmations;
        uint256 queuedAt; // timestamp of executeProposal(); 0 if not yet queued
        uint256 signerSetVersion; // snapshot; stale proposals are rejected on finalise
        bool executed;
        bool cancelled;
    }

    // =========================================================================
    // Batch donation input type
    // =========================================================================

    struct DonationEntry {
        uint256 monkId;
        uint256 units;
    }

    // =========================================================================
    // Chainlink VRF v2.5
    // =========================================================================

    bytes32 public keyHash;
    uint256 public s_subscriptionId;
    uint32 public callbackGasLimit = 500_000;
    uint16 public requestConfirmations = 3;
    uint32 private constant numWords = 1;
    bool public vrfNativePayment = true;

    // =========================================================================
    // LayerZero v2
    // =========================================================================

    ILayerZeroEndpointV2 public lzEndpoint;
    uint32 public trustedSrcEid;
    mapping(uint32 => bytes32) public peers;

    // =========================================================================
    // Round state
    // =========================================================================

    uint256 public currentRound;
    mapping(uint256 => RoundData) internal rounds;

    // round => monk => total donation units for that monk
    mapping(uint256 => mapping(uint256 => uint256)) public monkUnits;
    // round => monk => donor => units donated by that donor to that monk
    mapping(uint256 => mapping(uint256 => mapping(address => uint256)))
        public donorUnits;

    // =========================================================================
    // LayerZero replay / ordering
    // =========================================================================

    mapping(bytes32 => bool) public processedMessages;
    mapping(bytes32 => uint256) public lastNonceBySrc;
    bool public requireOrderedMessages;

    // =========================================================================
    // Mirrored L1 NFT ownership
    // =========================================================================

    mapping(uint256 => address) public tokenOwnerMirror;
    mapping(uint256 => uint256) public tokenOwnerMirrorNonce;

    // =========================================================================
    // Withdrawal accounting
    // =========================================================================

    mapping(address => uint256) public withdrawable;
    uint256 public totalWithdrawable;

    // =========================================================================
    // Statistics
    // =========================================================================

    mapping(uint256 => uint256) public selectionCount;
    mapping(address => uint256) public totalDonated;

    // =========================================================================
    // Configuration
    // =========================================================================

    address public devAddress;
    uint256 public donationUnit = 314159265358979; // 0.000314159265358979 ether
    uint256 public minDonationUnits = 1;
    uint256 public supporterClaimWindow = 7 days;
    uint256 public ownerClaimWindow = 7 days;
    uint256 public supportBp = 9500; // 95 %
    uint256 public nftOwnerBp = 300; //  3 %  — devBp is implicit: 2 %

    mapping(uint256 => uint256) public requestIdToRoundId;
    mapping(uint256 => bool) public requestRegistered;

    // =========================================================================
    // Carry-over pool
    // =========================================================================

    uint256 public carryOverPool;
    uint256 public globalReservedPools;
    uint256 public pendingRefundPool;
    uint256 public pendingDevPool; // dev shares awaiting sync by devAddress

    // =========================================================================
    // Optional Merkle claim path
    // =========================================================================

    mapping(uint256 => bytes32) public donationMerkleRoot;
    mapping(uint256 => bool) public donationMerkleSet;
    mapping(uint256 => mapping(uint256 => mapping(address => bool)))
        public supporterClaimedInRound;

    // =========================================================================
    // Multisig
    // =========================================================================

    address public multisigAddress;
    address[] public signers;
    uint256 public required;
    uint256 public signerSetVersion;

    uint256 public pauseEpoch;
    mapping(address => uint256) public pauseVotedEpoch;
    mapping(address => uint256) public pauseClearedEpoch;
    uint256 public pauseVoteCount;
    mapping(address => bool) public isSigner;
    mapping(uint256 => Proposal) public proposals;
    mapping(uint256 => mapping(address => bool)) public confirmed;
    uint256 public proposalCount;

    // =========================================================================
    // Events
    // =========================================================================

    event RoundStarted(uint256 indexed roundId, uint256 startTime);
    event DonationReceived(
        uint256 indexed roundId,
        address indexed donor,
        uint256 monkId,
        uint256 units,
        uint256 amountWei
    );
    event SelectionRequested(uint256 indexed roundId, uint256 requestId);
    event VRFRequestCleared(uint256 indexed roundId, uint256 staleRequestId);
    event SelectionFulfilled(
        uint256 indexed roundId,
        uint256 indexed monkId,
        uint256 supportPool,
        uint256 nftPool,
        uint256 devPool,
        uint256 requestId,
        uint256 roundTotalUnits,
        uint256 selectedMonkUnits
    );
    event SelectionHadNoSupporters(
        uint256 indexed roundId,
        uint256 indexed monkId,
        uint256 amount,
        uint256 carryOverAfter
    );
    event OwnerSynced(
        uint256 indexed roundId,
        uint256 indexed tokenId,
        address owner,
        uint256 sendNonce
    );
    event TokenOwnerMirrorUpdated(
        uint256 indexed tokenId,
        address owner,
        uint256 sendNonce
    );
    event OwnerSyncRejected(uint256 indexed roundId, uint8 reasonCode);
    event MessageProcessed(
        uint32 indexed srcEid,
        uint256 indexed payloadRoundId,
        uint256 sendNonce,
        bytes32 messageKey
    );

    event OwnerSyncFallback(
        uint256 indexed roundId,
        address recipient,
        uint256 amount
    );
    event OwnerPoolRedirected(
        uint256 indexed roundId,
        address indexed beneficiary,
        uint256 amount
    );
    event SupportClaimed(
        address indexed donor,
        uint256 indexed roundId,
        uint256 amount
    );
    event DevPoolSynced(uint256 indexed roundId, uint256 amount);
    event SupportUnclaimedSwept(
        uint256 indexed roundId,
        uint256 amount,
        address sweptTo
    );
    event RoundFinalized(uint256 indexed roundId);
    event Withdrawn(address indexed who, uint256 amount);
    event WithdrawableMigrated(
        address indexed from,
        address indexed to,
        uint256 amount
    );
    event EmergencyWithdrawn(
        address indexed executor,
        address indexed to,
        uint256 amount
    );
    event ConfigurationUpdated(uint8 indexed configId, uint256 value);
    event DevAddressUpdated(address oldDev, address newDev);
    event LayerZeroConfigUpdated(uint32 srcEid, bytes32 peer);

    event SkipMessageCalled(
        uint32 indexed srcEid,
        bytes32 sender,
        uint64 nonce
    );
    event RoundAutoStarted(
        uint256 indexed newRoundId,
        uint256 triggeredByRoundId
    );
    event CarryOverRolled(uint256 indexed roundId, uint256 amount);
    event CarryOverToppedUp(
        address indexed contributor,
        uint256 amount,
        uint256 newTotal
    );
    event RoundAborted(uint256 indexed roundId, uint256 refundableDonations);
    event DonorRefunded(
        address indexed donor,
        uint256 indexed roundId,
        uint256 indexed monkId,
        uint256 amount
    );

    event VRFSubscriptionIdUpdated(uint256 newSubId);

    event VRFConfigUpdated(
        uint32 callbackGasLimit,
        uint16 requestConfirmations,
        uint32 numWords
    );

    event OrderedMessagesRequirementChanged(bool required);
    event MerkleRootSet(uint256 indexed roundId, bytes32 root);

    event ProposalCreated(
        uint256 indexed id,
        address indexed proposer,
        bytes data
    );
    event ProposalConfirmed(uint256 indexed id, address indexed signer);
    event ProposalRevoked(uint256 indexed id, address indexed signer);
    event ProposalQueued(uint256 indexed id, uint256 executableAfter);
    event ProposalExecuted(uint256 indexed id, address indexed executor);
    event ProposalCancelled(uint256 indexed id, address indexed canceller);
    event SignerAdded(address indexed signer);
    event SignerRemoved(address indexed signer);
    event RequirementChanged(uint256 newRequired);
    event SignerSetVersionChanged(uint256 newVersion);
    event PauseVoteCast(
        address indexed signer,
        uint256 voteCount,
        uint256 required
    );
    event PauseVotesCleared(address indexed clearedBy);

    // =========================================================================
    // Errors
    // =========================================================================

    error InvalidMonkId();
    error InvalidRoundState();
    error InvalidDonationAmount();
    error DonationClosed();
    error DonationRoundChanged(uint256 expectedRound, uint256 actualRound);
    error RoundNotAwaitingOwner();
    error OwnerNotSynced();
    error OwnerWindowActive();
    error SupportWindowActive();
    error SupportWindowClosed();
    error SupportClaimsFinalized();
    error SupportClaimsNotYetFinalized();
    error InsufficientDonorUnits();
    error ZeroAddress();
    error InvalidChainId();
    error InvalidPayload();
    error MessageAlreadyProcessed();
    error VRFRequestNotFound();
    error DirectETHNotAccepted();
    error VRFTimeoutNotElapsed();
    error RoundNotAborted();
    error WrongRound();
    error InvalidOwnerAddress();
    error InvalidVRFConfig();
    error AccountingInvariantBroken();
    error SameAddress();
    error InvalidBeneficiary();
    error AlreadyClaimed();
    error EmptyBatch();
    error BatchPaymentMismatch();
    error BatchTooLarge();
    error MerkleUnitsExceedOnChain();
    error MerkleUnitsMismatch();

    error NotASigner();
    error AlreadyConfirmed();
    error NotConfirmed();
    error ProposalAlreadyQueued();
    error TimelockNotElapsed();
    error ExecutionWindowExpired();
    error ProposalNotQueued();
    error ProposalExpired();
    error ProposalAlreadyExecuted();
    error ProposalIsCancelled();
    error InsufficientConfirmations();
    error ExecutionFailed();
    error InvalidSignerConfig();
    error SignerAlreadyExists();
    error SignerNotFound();
    error CannotRemoveRequiredSigner();
    error NotProposer();
    error SignerSetChanged();
    error NotLzEndpoint();
    error InvalidRound();
    error NotMultisig();
    error UnknownProposal();
    error RoundNotStuck();
    error NoActiveVRFRequest();
    error OutOfOrder();
    error InvalidRemoteLength();
    error NoValueSent();
    error RoundNotInClaimPeriod();
    error MerkleRootAlreadySet();
    error MerkleRootNotSet();
    error ZeroUnits();
    error WrongSelectedMonk();
    error TotalUnitsMustBePositive();
    error InvalidMerkleProof();
    error NoWithdrawableBalance();
    error NotDevAddress();
    error NotNftOwner();
    error ETHTransferFailed();
    error ExceedsAvailableBalance();
    error UnitMustBePositive();
    error UnitExceedsMaximum();
    error DonationsAlreadyReceived();
    error MinMustBePositive();
    error WindowMustBePositive();
    error WindowExceedsMaximum();
    error RoundAlreadyInProgress();
    error SplitExceedsBasisPoints();
    error SupportShareIsZero();
    error AlreadyVotedToPause();
    error NoActivePauseVote();
    error ContractPaused();
    error OwnerWindowClosed();

    // =========================================================================
    // Modifiers
    // =========================================================================

    modifier onlyLzEndpoint() {
        if (msg.sender != address(lzEndpoint)) revert NotLzEndpoint();
        _;
    }

    modifier validMonkId(uint256 monkId) {
        if (monkId < 1 || monkId > MAX_MONK_ID) revert InvalidMonkId();
        _;
    }

    modifier validRound(uint256 roundId) {
        if (roundId < 1 || roundId > currentRound) revert InvalidRound();
        _;
    }

    /// @dev Restricts a function to calls from the Gnosis Safe multisig wallet.
    modifier onlyMultisig() {
        if (msg.sender != multisigAddress) revert NotMultisig();
        _;
    }

    /// @dev Any single signer may call.
    modifier onlySigner() {
        if (!isSigner[msg.sender]) revert NotASigner();
        _;
    }

    // =========================================================================
    // Constructor
    // =========================================================================

    constructor(
        address _vrfCoordinator,
        bytes32 _keyHash,
        uint256 _subId,
        address _lzEndpoint,
        uint32 _trustedSrcEid,
        bytes32 _trustedPeer,
        address _devAddress,
        address[] memory _signers,
        address _multisigAddress
    ) VRFConsumerBaseV2Plus(_vrfCoordinator) {
        if (_vrfCoordinator == address(0)) revert ZeroAddress();
        if (_keyHash == bytes32(0)) revert InvalidVRFConfig();
        if (_subId == 0) revert InvalidVRFConfig();
        if (_lzEndpoint == address(0)) revert ZeroAddress();
        if (_trustedSrcEid == 0) revert InvalidChainId();
        if (_trustedPeer == bytes32(0)) revert ZeroAddress();
        if (_devAddress == address(0)) revert ZeroAddress();
        if (_multisigAddress == address(0)) revert ZeroAddress();
        if (_signers.length == 0) revert InvalidSignerConfig();

        keyHash = _keyHash;
        s_subscriptionId = _subId;
        lzEndpoint = ILayerZeroEndpointV2(_lzEndpoint);
        trustedSrcEid = _trustedSrcEid;
        peers[_trustedSrcEid] = _trustedPeer;
        devAddress = _devAddress;
        multisigAddress = _multisigAddress;

        for (uint256 i = 0; i < _signers.length; ) {
            address s = _signers[i];
            if (s == address(0)) revert ZeroAddress();
            if (isSigner[s]) revert SignerAlreadyExists();
            isSigner[s] = true;
            signers.push(s);
            emit SignerAdded(s);
            unchecked {
                ++i;
            }
        }
        required = 1;
        pauseEpoch = 1;
        emit RequirementChanged(1);

        // Register the deployer as the delegate on the LayerZero Endpoint
        // so the Endpoint recognises this contract as a valid OApp.
        lzEndpoint.setDelegate(msg.sender);

        currentRound = 1;
        rounds[currentRound].startTime = block.timestamp;
        rounds[currentRound].state = RoundState.DONATING;
        emit RoundStarted(currentRound, block.timestamp);
    }

    // =========================================================================
    // Multisig — Managed via Gnosis Safe
    // =========================================================================

    function setSigner(address signer, bool active) external onlyMultisig {
        if (signer == address(0)) revert ZeroAddress();
        isSigner[signer] = active;
        if (active) {
            emit SignerAdded(signer);
        } else {
            emit SignerRemoved(signer);
        }
    }

    // =========================================================================
    // Donations
    // =========================================================================

    /// @notice Donate ETH to a monk for the current round.
    ///         VRF is triggered once every monk has been selected.
    function donate(
        uint256 monkId
    ) external payable nonReentrant whenNotPaused validMonkId(monkId) {
        uint256 rid = currentRound;
        RoundData storage round = rounds[rid];
        if (round.state != RoundState.DONATING) revert DonationClosed();
        uint256 unit = donationUnit;
        if (unit == 0) revert InvalidDonationAmount();
        if (msg.value % unit != 0) revert InvalidDonationAmount();

        uint256 units = msg.value / unit;
        if (units < minDonationUnits) revert InvalidDonationAmount();

        _applyDonation(rid, round, monkId, units, msg.value);

        if (round.selectedCount == TOTAL_MONKS) {
            _requestSelectionForRound(rid);
        }
    }

    /// @notice Donate ETH to multiple monks in a single call.
    ///         msg.value must equal sum(entries[i].units) * donationUnit.
    function donateBatch(
        DonationEntry[] calldata entries
    ) external payable nonReentrant whenNotPaused {
        _donateBatch(currentRound, entries);
    }

    /// @notice Credit this batch only if the submitted round is still current.
    function donateBatchForRound(
        uint256 expectedRound,
        DonationEntry[] calldata entries
    ) external payable nonReentrant whenNotPaused {
        uint256 rid = currentRound;
        if (expectedRound != rid) revert DonationRoundChanged(expectedRound, rid);
        _donateBatch(rid, entries);
    }

    function _donateBatch(uint256 rid, DonationEntry[] calldata entries) internal {
        uint256 n = entries.length;
        if (n == 0) revert EmptyBatch();
        if (n > MAX_BATCH_SIZE) revert BatchTooLarge();

        RoundData storage round = rounds[rid];
        if (round.state != RoundState.DONATING) revert DonationClosed();

        uint256 unit = donationUnit;
        if (unit == 0) revert InvalidDonationAmount();
        uint256 minU = minDonationUnits;

        uint256 totalAmount;
        for (uint256 i = 0; i < n; ) {
            uint256 mId = entries[i].monkId;
            uint256 units = entries[i].units;
            if (mId < 1 || mId > MAX_MONK_ID) revert InvalidMonkId();
            if (units < minU) revert InvalidDonationAmount();
            uint256 amt = units * unit; // Solidity 0.8: overflows revert
            totalAmount += amt;
            _applyDonation(rid, round, mId, units, amt);
            unchecked {
                ++i;
            }
        }

        // Enforce exact payment after all entries are applied so a mismatch
        // reverts the entire batch cleanly.
        if (msg.value != totalAmount) revert BatchPaymentMismatch();

        // Check VRF trigger once — deferred so no mid-loop state corruption.
        if (round.selectedCount == TOTAL_MONKS) {
            _requestSelectionForRound(rid);
        }
    }

    /// @dev Core donation accounting for a single (monkId, donor) pair.
    function _applyDonation(
        uint256 roundId,
        RoundData storage round,
        uint256 monkId,
        uint256 units,
        uint256 amount
    ) internal {
        uint256 prevUnits = monkUnits[roundId][monkId];
        donorUnits[roundId][monkId][msg.sender] += units;
        monkUnits[roundId][monkId] = prevUnits + units;
        round.totalUnits += units;
        round.totalDonations += amount;
        totalDonated[msg.sender] += amount;

        if (prevUnits == 0) {
            round.selectedCount++;
        }

        emit DonationReceived(roundId, msg.sender, monkId, units, amount);
    }

    // =========================================================================
    // Carry-over top-up
    // =========================================================================

    /// @notice Contribute ETH to the carry-over pool.
    function topUpCarryOver() external payable nonReentrant whenNotPaused {
        if (msg.value == 0) revert NoValueSent();
        carryOverPool += msg.value;
        emit CarryOverToppedUp(msg.sender, msg.value, carryOverPool);
    }

    // =========================================================================
    // VRF
    // =========================================================================

    /// @dev Transitions the round to SELECTION_PENDING and issues a VRF request.
    function _requestSelectionForRound(uint256 roundId) internal {
        RoundData storage round = rounds[roundId];
        if (round.state != RoundState.DONATING) revert InvalidRoundState();

        round.state = RoundState.SELECTION_PENDING;
        // Snapshot config at VRF trigger time so each round’s claim windows
        // are independent of any subsequent governance changes.
        round.snapshotDonationUnit = donationUnit;
        round.snapshotSupportClaimWindow = supporterClaimWindow;
        round.snapshotOwnerClaimWindow = ownerClaimWindow;
        round.snapshotSupportBp = supportBp;
        round.snapshotNftOwnerBp = nftOwnerBp;
        // Only stamp vrfRequestedAt on the first request for this round.
        if (round.vrfRequestedAt == 0) {
            round.vrfRequestedAt = block.timestamp;
        }

        uint256 requestId = IVRFCoordinatorV2Plus(s_vrfCoordinator)
            .requestRandomWords(
                VRFV2PlusClient.RandomWordsRequest({
                    keyHash: keyHash,
                    subId: s_subscriptionId,
                    requestConfirmations: requestConfirmations,
                    callbackGasLimit: callbackGasLimit,
                    numWords: numWords,
                    extraArgs: VRFV2PlusClient._argsToBytes(
                        VRFV2PlusClient.ExtraArgsV1({
                            nativePayment: vrfNativePayment
                        })
                    )
                })
            );
        round.lastRequestId = requestId;
        round.requestActive = true;
        requestIdToRoundId[requestId] = roundId;
        requestRegistered[requestId] = true;

        emit SelectionRequested(roundId, requestId);
    }

    /// @notice Re-issue VRF for a round stuck in SELECTION_PENDING.
    function retrySelection(
        uint256 roundId
    ) external onlyMultisig validRound(roundId) {
        RoundData storage round = rounds[roundId];
        if (round.state != RoundState.SELECTION_PENDING) revert RoundNotStuck();
        if (!round.requestActive) revert NoActiveVRFRequest();
        emit VRFRequestCleared(roundId, round.lastRequestId);
        round.requestActive = false;
        round.state = RoundState.DONATING;
        _requestSelectionForRound(roundId);
    }

    /// @notice Abort a round stuck in SELECTION_PENDING for longer than VRF_ABORT_TIMEOUT.
    function abortStuckRound(
        uint256 roundId
    ) external onlyMultisig validRound(roundId) {
        RoundData storage round = rounds[roundId];
        if (round.state != RoundState.SELECTION_PENDING) revert RoundNotStuck();
        if (!round.requestActive) revert NoActiveVRFRequest();
        if (block.timestamp < round.vrfRequestedAt + VRF_ABORT_TIMEOUT)
            revert VRFTimeoutNotElapsed();

        round.requestActive = false;
        round.state = RoundState.ABORTED;

        // Restore carry-over portion; only user-funded donations are refundable.
        uint256 carryBack = round.carryOverApplied;
        if (carryBack > 0) {
            carryOverPool += carryBack;
        }
        uint256 refundableDonations = round.totalDonations - carryBack;
        pendingRefundPool += refundableDonations;

        // Advance to the next round so new donations can flow in.
        _startNextRoundInternal(false);

        emit RoundAborted(roundId, refundableDonations);
    }

    /// @notice Fast-path abort callable by any single signer after SIGNER_ABORT_TIMEOUT.
    ///         Bypasses the governance timelock at the cost of a longer initial wait.
    function signerAbortStuckRound(
        uint256 roundId
    ) external onlySigner nonReentrant validRound(roundId) {
        RoundData storage round = rounds[roundId];
        if (round.state != RoundState.SELECTION_PENDING) revert RoundNotStuck();
        if (!round.requestActive) revert NoActiveVRFRequest();
        if (block.timestamp < round.vrfRequestedAt + SIGNER_ABORT_TIMEOUT)
            revert VRFTimeoutNotElapsed();

        round.requestActive = false;
        round.state = RoundState.ABORTED;

        uint256 carryBack = round.carryOverApplied;
        if (carryBack > 0) {
            carryOverPool += carryBack;
        }
        uint256 refundableDonations = round.totalDonations - carryBack;
        pendingRefundPool += refundableDonations;

        _startNextRoundInternal(false);

        emit RoundAborted(roundId, refundableDonations);
    }

    /// @notice Reclaim a donation from an aborted round.
    function supportRefund(
        uint256 roundId,
        uint256 monkId
    ) external nonReentrant validRound(roundId) validMonkId(monkId) {
        RoundData storage round = rounds[roundId];
        if (round.state != RoundState.ABORTED) revert RoundNotAborted();

        uint256 units = donorUnits[roundId][monkId][msg.sender];
        if (units == 0) revert InsufficientDonorUnits();

        donorUnits[roundId][monkId][msg.sender] = 0;

        uint256 refundAmount = units * round.snapshotDonationUnit;
        withdrawable[msg.sender] += refundAmount;
        totalWithdrawable += refundAmount;
        pendingRefundPool -= refundAmount;

        if (totalDonated[msg.sender] >= refundAmount) {
            totalDonated[msg.sender] -= refundAmount;
        } else {
            totalDonated[msg.sender] = 0;
        }

        emit DonorRefunded(msg.sender, roundId, monkId, refundAmount);
    }

    /// @notice Reclaim donations for multiple monks from an aborted round.
    function supportRefundBatch(
        uint256 roundId,
        uint256[] calldata monkIds
    ) external nonReentrant validRound(roundId) {
        if (monkIds.length == 0) revert EmptyBatch();
        if (monkIds.length > MAX_BATCH_SIZE) revert BatchTooLarge();
        RoundData storage round = rounds[roundId];
        if (round.state != RoundState.ABORTED) revert RoundNotAborted();

        uint256 totalRefund;
        uint256 len = monkIds.length;
        for (uint256 i = 0; i < len; ) {
            uint256 monkId = monkIds[i];
            if (monkId < 1 || monkId > MAX_MONK_ID) revert InvalidMonkId();
            uint256 units = donorUnits[roundId][monkId][msg.sender];
            if (units > 0) {
                donorUnits[roundId][monkId][msg.sender] = 0;
                uint256 refund = units * round.snapshotDonationUnit;
                totalRefund += refund;
                emit DonorRefunded(msg.sender, roundId, monkId, refund);
            }
            unchecked {
                ++i;
            }
        }
        if (totalRefund == 0) revert InsufficientDonorUnits();

        withdrawable[msg.sender] += totalRefund;
        totalWithdrawable += totalRefund;
        pendingRefundPool -= totalRefund;
        if (totalDonated[msg.sender] >= totalRefund) {
            totalDonated[msg.sender] -= totalRefund;
        } else {
            totalDonated[msg.sender] = 0;
        }
    }

    /// @dev Chainlink VRF callback. Selects the selected monk and splits the donations.
    function fulfillRandomWords(
        uint256 requestId,
        uint256[] calldata randomWords
    ) internal override {
        uint256 roundId = requestIdToRoundId[requestId];
        if (!requestRegistered[requestId]) revert VRFRequestNotFound();
        if (randomWords.length == 0) revert InvalidPayload();

        RoundData storage round = rounds[roundId];
        if (!round.requestActive) revert InvalidRoundState();
        if (round.lastRequestId != requestId) revert InvalidRoundState();

        round.requestActive = false;

        uint256 selectedMonk = (randomWords[0] % TOTAL_MONKS) + 1;
        uint256 selectedMonkUnits = monkUnits[roundId][selectedMonk];
        round.selectedMonk = selectedMonk;
        round.selectedMonkTotalUnits = selectedMonkUnits;

        uint256 supportShare = (round.totalDonations *
            round.snapshotSupportBp) / BASIS_POINTS;

        selectionCount[selectedMonk]++;

        if (selectedMonkUnits == 0) {
            _finalizeSelectionWithoutSupporters(
                round,
                roundId,
                requestId,
                selectedMonk,
                supportShare
            );
            _startNextRoundInternal(true);
            return;
        }

        uint256 nftShare = (round.totalDonations * round.snapshotNftOwnerBp) /
            BASIS_POINTS;
        uint256 devShare = round.totalDonations - supportShare - nftShare;

        _finalizeSelectionWithSupporters(
            round,
            roundId,
            requestId,
            selectedMonk,
            supportShare,
            nftShare,
            devShare
        );

        _startNextRoundInternal(true);
    }

    function _creditRoundNftOwner(
        uint256 roundId,
        RoundData storage round,
        uint256 tokenId,
        address owner,
        uint256 sendNonce,
        bool consumeReservedPool
    ) internal {
        round.nftOwnerSynced = true;
        round.nftOwnerAddress = owner;

        uint256 ownerPool = round.nftOwnerPool;
        if (ownerPool > 0) {
            withdrawable[owner] += ownerPool;
            totalWithdrawable += ownerPool;

            if (consumeReservedPool) {
                assert(ownerPool <= round.reservedNftOwnerPool);
                round.reservedNftOwnerPool -= ownerPool;
                globalReservedPools -= ownerPool;
            }
        }

        emit OwnerSynced(roundId, tokenId, owner, sendNonce);
    }

    function _completeSupportClaims(
        uint256 roundId,
        RoundData storage round
    ) internal {
        round.supportClaimFinalized = true;
        if (round.nftOwnerSynced) {
            round.state = RoundState.FINALIZED;
            emit RoundFinalized(roundId);
            return;
        }
        round.state = RoundState.AWAITING_OWNER_SYNC;
    }

    function _finalizeAwaitingOwnerSync(
        uint256 roundId,
        RoundData storage round,
        uint256 tokenId,
        address owner,
        uint256 sendNonce
    ) internal {
        _creditRoundNftOwner(roundId, round, tokenId, owner, sendNonce, true);

        round.state = RoundState.OWNER_SYNCED;
        if (round.supportClaimFinalized) {
            round.state = RoundState.FINALIZED;
            emit RoundFinalized(roundId);
            return;
        }

        if (round.supportClaimDeadline == 0) {
            round.supportClaimDeadline =
                block.timestamp +
                round.snapshotSupportClaimWindow;
        }
        round.state = RoundState.SUPPORT_CLAIM_PERIOD;
    }

    function _finalizeSelectionWithoutSupporters(
        RoundData storage round,
        uint256 roundId,
        uint256 requestId,
        uint256 selectedMonk,
        uint256 supportShare
    ) internal {
        // Safety net: selected monk has no supporters.
        // Move supporter share to carry-over.
        carryOverPool += supportShare;

        uint256 remaining = round.totalDonations - supportShare;
        uint256 nftShare = (remaining * round.snapshotNftOwnerBp) /
            BASIS_POINTS;
        uint256 devShare = remaining - nftShare;

        round.nftOwnerPool = nftShare;
        round.devPool = devShare;

        pendingDevPool += devShare;

        round.supportClaimDeadline = block.timestamp;
        round.supportClaimFinalized = true;

        if (nftShare > 0) {
            round.reservedNftOwnerPool = nftShare;
            globalReservedPools += nftShare;
            round.nftOwnerClaimDeadline =
                block.timestamp +
                round.snapshotOwnerClaimWindow;
            round.state = RoundState.AWAITING_OWNER_SYNC;
        } else {
            round.nftOwnerSynced = true;
            round.nftOwnerClaimDeadline = block.timestamp;
            round.state = RoundState.FINALIZED;
        }

        emit SelectionHadNoSupporters(
            roundId,
            selectedMonk,
            supportShare,
            carryOverPool
        );
        emit SelectionFulfilled(
            roundId,
            selectedMonk,
            0,
            nftShare,
            devShare,
            requestId,
            round.totalUnits,
            0
        );

        if (round.state == RoundState.FINALIZED) {
            emit RoundFinalized(roundId);
        }
    }

    function _finalizeSelectionWithSupporters(
        RoundData storage round,
        uint256 roundId,
        uint256 requestId,
        uint256 selectedMonk,
        uint256 supportShare,
        uint256 nftShare,
        uint256 devShare
    ) internal {
        round.supporterPool = supportShare;
        round.nftOwnerPool = nftShare;
        round.devPool = devShare;
        round.reservedSupportPool = supportShare;
        globalReservedPools += supportShare;

        pendingDevPool += devShare;
        round.supportClaimDeadline =
            block.timestamp +
            round.snapshotSupportClaimWindow;

        if (nftShare > 0) {
            round.reservedNftOwnerPool = nftShare;
            globalReservedPools += nftShare;
            round.nftOwnerClaimDeadline =
                block.timestamp +
                round.snapshotOwnerClaimWindow;
        } else {
            round.nftOwnerSynced = true;
            round.nftOwnerClaimDeadline = block.timestamp;
        }
        round.state = RoundState.SUPPORT_CLAIM_PERIOD;

        emit SelectionFulfilled(
            roundId,
            selectedMonk,
            supportShare,
            nftShare,
            devShare,
            requestId,
            round.totalUnits,
            round.selectedMonkTotalUnits
        );
    }

    // =========================================================================
    // LayerZero receive
    // =========================================================================

    function setLayerZeroConfig(
        address _lzEndpoint,
        uint32 _trustedSrcEid,
        bytes32 _trustedPeer
    ) external onlyMultisig {
        // Zero endpoint makes lzReceive permanently unreachable.
        if (_lzEndpoint == address(0)) revert ZeroAddress();
        // EID 0 is not a valid LayerZero endpoint ID; disables message receipt.
        if (_trustedSrcEid == 0) revert InvalidChainId();
        if (_trustedPeer == bytes32(0)) revert ZeroAddress();
        lzEndpoint = ILayerZeroEndpointV2(_lzEndpoint);
        trustedSrcEid = _trustedSrcEid;
        peers[_trustedSrcEid] = _trustedPeer;
        emit LayerZeroConfigUpdated(_trustedSrcEid, _trustedPeer);
    }

    /// @notice Convenience wrapper: set the peer for trustedSrcEid from a plain address.
    function setTrustedRemoteAsAddress(address _remote) external onlyMultisig {
        if (_remote == address(0)) revert ZeroAddress();
        bytes32 peer = bytes32(uint256(uint160(_remote)));
        peers[trustedSrcEid] = peer;
        emit LayerZeroConfigUpdated(trustedSrcEid, peer);
    }

    /// @notice Toggle ordered-message mode. When enabled, messages must carry
    ///         strictly incrementing nonces per source.
    ///
    ///         Toggling OFF does not re-admit messages whose nonces are already
    ///         in processedMessages, but it does allow delivery to resume if a
    ///         gap exists in lastNonceBySrc (e.g. caused by a skipped message).
    ///
    ///         When enabling after messages have been processed, bootstrapNonce
    ///         seeds the cursor to the last known processed sendNonce so the
    ///         next message (bootstrapNonce + 1) is accepted.
    ///
    ///         When disabling (v == false), bootstrapNonce is ignored.
    ///         When enabling with bootstrapNonce == 0, the cursor is not
    ///         modified (safe only if no messages have been processed yet).
    ///
    /// @param v               True to enable, false to disable.
    /// @param bootstrapNonce  Last processed sendNonce to seed the cursor.
    ///                        Pass 0 when enabling from genesis (no prior
    ///                        messages) or when disabling.
    function setRequireOrderedMessages(
        bool v,
        uint256 bootstrapNonce
    ) external onlyMultisig {
        if (v && bootstrapNonce > 0) {
            bytes32 peer = peers[trustedSrcEid];
            bytes32 srcKey = keccak256(abi.encode(trustedSrcEid, peer));
            lastNonceBySrc[srcKey] = bootstrapNonce;
        }
        requireOrderedMessages = v;
        emit OrderedMessagesRequirementChanged(v);
    }

    /// @notice Skip a stuck inbound message on the LZ v2 channel and
    ///         optionally advance the internal ordered-nonce cursor.
    ///
    /// @dev    LZ v2 does not block the channel on revert like v1 did.
    ///         Instead, skip() discards a specific nonce so the channel can
    ///         proceed past a permanently invalid message. The governance
    ///         proposal system routes through address(this).call() and cannot
    ///         reach external contracts; this wrapper is the only on-chain
    ///         recovery path. Has no whenNotPaused modifier because recovering
    ///         the channel may be a prerequisite to unpausing.
    ///
    ///         When ordered mode is active, skipping a message at the LZ
    ///         endpoint without advancing lastNonceBySrc creates an
    ///         irrecoverable gap. sendNonceToConsume lets the multisig advance
    ///         the cursor in lockstep. Pass 0 when ordered mode is off.
    function skipMessage(
        uint64 _nonce,
        uint256 sendNonceToConsume
    ) external onlyMultisig {
        bytes32 peer = peers[trustedSrcEid];
        lzEndpoint.skip(address(this), trustedSrcEid, peer, _nonce);

        // Advance the internal cursor so subsequent messages are not blocked.
        if (sendNonceToConsume > 0) {
            bytes32 srcKey = keccak256(abi.encode(trustedSrcEid, peer));
            uint256 last = lastNonceBySrc[srcKey];

            if (sendNonceToConsume != last + 1) revert OutOfOrder();
            lastNonceBySrc[srcKey] = sendNonceToConsume;
        }

        emit SkipMessageCalled(trustedSrcEid, peer, _nonce);
    }

    /// @dev Advances ordered-mode nonce tracking for a terminally rejected message.
    ///      Caller must invoke this only after verifying sendNonce == last + 1.
    function _consumeOrderedNonce(bytes32 srcKey, uint256 sendNonce) internal {
        if (requireOrderedMessages) {
            lastNonceBySrc[srcKey] = sendNonce;
        }
    }

    function _applyTokenOwnerMirror(
        uint256 tokenId,
        address owner,
        uint256 sendNonce
    ) internal returns (bool updated) {
        if (sendNonce <= tokenOwnerMirrorNonce[tokenId]) {
            return false;
        }
        // Reject address(0): burned NFTs should not overwrite valid mirror entries.
        if (owner == address(0)) {
            return false;
        }

        tokenOwnerMirror[tokenId] = owner;
        tokenOwnerMirrorNonce[tokenId] = sendNonce;
        emit TokenOwnerMirrorUpdated(tokenId, owner, sendNonce);
        return true;
    }

    /// @notice LayerZero v2 callback. Validates the source, decodes the owner-sync
    ///         payload, updates the mirrored L1 owner, and optionally finalizes an
    ///         AWAITING_OWNER_SYNC round for backward compatibility.
    ///
    /// @dev    Payload: abi.encode(roundId, tokenId, owner, nonce) from L1.
    ///         roundId == 0 is the continuous owner-mirror path emitted by monk1
    ///         on mint/transfer. roundId != 0 remains supported for legacy
    ///         MonkOwnerSyncL1-based round settlement.
    ///
    ///         Every accepted payload updates the token owner mirror first. If a
    ///         legacy roundId is present and that round is still awaiting owner
    ///         confirmation, the same payload also releases the reserved owner pool.
    function lzReceive(
        Origin calldata _origin,
        bytes32,
        bytes calldata _message,
        address,
        bytes calldata
    ) external payable onlyLzEndpoint nonReentrant {
        if (paused()) revert ContractPaused();

        // ── Source authentication ──
        if (_origin.srcEid != trustedSrcEid) revert InvalidChainId();

        bytes32 expectedPeer = peers[_origin.srcEid];
        if (_origin.sender != expectedPeer) {
            emit OwnerSyncRejected(0, OWNER_SYNC_REJECT_SRC_ADDR_MISMATCH);
            return;
        }

        // ── Decode payload ──
        (
            uint256 payloadRoundId,
            uint256 tokenId,
            address owner,
            uint256 sendNonce
        ) = abi.decode(_message, (uint256, uint256, address, uint256));

        // ── Pre-compute keys ──
        bytes32 messageKey = keccak256(
            abi.encode(_origin.srcEid, _origin.sender, sendNonce)
        );
        bytes32 srcKey = keccak256(abi.encode(_origin.srcEid, _origin.sender));

        // ── Ordered-nonce pre-check ──
        // Revert on out-of-order so LZ v2 retries after the gap is filled.
        if (requireOrderedMessages) {
            uint256 last = lastNonceBySrc[srcKey];
            if (last == type(uint256).max || sendNonce != last + 1) {
                revert OutOfOrder();
            }
        }

        // ── Replay guard ──
        if (processedMessages[messageKey]) revert MessageAlreadyProcessed();

        // ── Business-logic validation ──
        if (tokenId < 1 || tokenId > MAX_MONK_ID) {
            _consumeOrderedNonce(srcKey, sendNonce);
            emit OwnerSyncRejected(
                payloadRoundId,
                OWNER_SYNC_REJECT_TOKEN_OUT_OF_RANGE
            );
            return;
        }

        // ── Commit state ──
        _consumeOrderedNonce(srcKey, sendNonce);
        processedMessages[messageKey] = true;

        emit MessageProcessed(
            _origin.srcEid,
            payloadRoundId,
            sendNonce,
            messageKey
        );

        // ── Update the mirrored L1 owner ────
        if (!_applyTokenOwnerMirror(tokenId, owner, sendNonce)) {
            emit OwnerSyncRejected(
                payloadRoundId,
                OWNER_SYNC_REJECT_STALE_OWNER_SYNC
            );
            return;
        }

        if (payloadRoundId == 0) {
            return;
        }

        if (payloadRoundId > currentRound) {
            emit OwnerSyncRejected(
                payloadRoundId,
                OWNER_SYNC_REJECT_INVALID_ROUND
            );
            return;
        }

        RoundData storage round = rounds[payloadRoundId];
        if (block.timestamp > round.nftOwnerClaimDeadline) {
            emit OwnerSyncRejected(
                payloadRoundId,
                OWNER_SYNC_REJECT_STALE_OWNER_SYNC
            );
            return;
        }
        if (
            round.nftOwnerSynced ||
            (round.state != RoundState.AWAITING_OWNER_SYNC &&
                round.state != RoundState.SUPPORT_CLAIM_PERIOD)
        ) {
            emit OwnerSyncRejected(
                payloadRoundId,
                OWNER_SYNC_REJECT_NOT_AWAITING_OWNER
            );
            return;
        }
        if (round.selectedMonk != tokenId) {
            emit OwnerSyncRejected(
                payloadRoundId,
                OWNER_SYNC_REJECT_WRONG_SELECTED_TOKEN
            );
            return;
        }

        address settlementOwner = owner == address(0) ? devAddress : owner;
        _finalizeAwaitingOwnerSync(
            payloadRoundId,
            round,
            tokenId,
            settlementOwner,
            sendNonce
        );
    }

    /// @notice Finalize an AWAITING_OWNER_SYNC round using the already-mirrored
    ///         L1 owner. Only callable by the mirrored NFT owner.
    function finalizeRoundWithSyncedOwner(
        uint256 roundId
    ) external nonReentrant whenNotPaused validRound(roundId) {
        RoundData storage round = rounds[roundId];
        if (
            round.nftOwnerSynced ||
            (round.state != RoundState.AWAITING_OWNER_SYNC &&
                round.state != RoundState.SUPPORT_CLAIM_PERIOD)
        ) {
            revert RoundNotAwaitingOwner();
        }

        if (block.timestamp > round.nftOwnerClaimDeadline) {
            revert OwnerWindowClosed();
        }

        address mirroredOwner = tokenOwnerMirror[round.selectedMonk];
        if (mirroredOwner == address(0)) revert OwnerNotSynced();
        if (msg.sender != mirroredOwner) revert NotNftOwner();

        _finalizeAwaitingOwnerSync(
            roundId,
            round,
            round.selectedMonk,
            mirroredOwner,
            tokenOwnerMirrorNonce[round.selectedMonk]
        );
    }

    // =========================================================================
    // NFT owner fallback
    // =========================================================================

    /// @notice Called by anyone once nftOwnerClaimDeadline has passed.
    ///         Redirects the NFT owner pool to `beneficiary` or devAddress.
    function nftOwnerFallback(
        uint256 roundId,
        address beneficiary
    ) external nonReentrant whenNotPaused validRound(roundId) {
        if (beneficiary != address(0) && beneficiary != msg.sender)
            revert InvalidBeneficiary();

        RoundData storage round = rounds[roundId];
        if (
            round.nftOwnerSynced ||
            (round.state != RoundState.AWAITING_OWNER_SYNC &&
                round.state != RoundState.SUPPORT_CLAIM_PERIOD)
        ) {
            revert RoundNotAwaitingOwner();
        }
        if (block.timestamp <= round.nftOwnerClaimDeadline)
            revert OwnerWindowActive();

        address recipient = (beneficiary != address(0))
            ? msg.sender
            : devAddress;

        uint256 ownerPool = round.nftOwnerPool;
        if (ownerPool > 0) {
            withdrawable[recipient] += ownerPool;
            totalWithdrawable += ownerPool;
            assert(ownerPool <= round.reservedNftOwnerPool);
            round.reservedNftOwnerPool -= ownerPool;
            globalReservedPools -= ownerPool;
        }

        round.nftOwnerSynced = true;
        round.nftOwnerAddress = recipient;
        emit OwnerSyncFallback(roundId, recipient, ownerPool);
        if (recipient != devAddress) {
            emit OwnerPoolRedirected(roundId, recipient, ownerPool);
        }
        if (round.supportClaimFinalized) {
            round.state = RoundState.FINALIZED;
            emit RoundFinalized(roundId);
            return;
        }
        if (round.supportClaimDeadline == 0) {
            round.supportClaimDeadline =
                block.timestamp +
                round.snapshotSupportClaimWindow;
        }
        round.state = RoundState.SUPPORT_CLAIM_PERIOD;
    }

    // =========================================================================
    // Dev pool sync
    // =========================================================================

    /// @notice Release all accumulated dev shares into withdrawable[devAddress].
    ///         Only callable by devAddress. No expiry — permanently available.
    function syncDevPool() external nonReentrant whenNotPaused {
        if (msg.sender != devAddress) revert NotDevAddress();
        uint256 amount = pendingDevPool;
        if (amount == 0) revert NoWithdrawableBalance();
        pendingDevPool = 0;
        withdrawable[devAddress] += amount;
        totalWithdrawable += amount;
        emit DevPoolSynced(0, amount);
    }

    // =========================================================================
    // Donor claim
    // =========================================================================

    /// @notice Claim the caller's proportional share of the supporter pool.
    function supporterClaim(
        uint256 roundId
    ) external nonReentrant whenNotPaused validRound(roundId) {
        RoundData storage round = rounds[roundId];
        if (round.state != RoundState.SUPPORT_CLAIM_PERIOD)
            revert InvalidRoundState();
        if (round.supportClaimFinalized) revert SupportClaimsFinalized();
        if (block.timestamp > round.supportClaimDeadline)
            revert SupportWindowClosed();

        if (supporterClaimedInRound[roundId][round.selectedMonk][msg.sender])
            revert AlreadyClaimed();

        uint256 units = donorUnits[roundId][round.selectedMonk][msg.sender];
        if (units == 0) revert InsufficientDonorUnits();

        donorUnits[roundId][round.selectedMonk][msg.sender] = 0;

        supporterClaimedInRound[roundId][round.selectedMonk][msg.sender] = true;

        uint256 totalUnits = round.selectedMonkTotalUnits;
        if (totalUnits == 0) revert InsufficientDonorUnits();

        uint256 share = (round.supporterPool * units) / totalUnits;

        // Cap to remaining reserved pool.
        if (share > round.reservedSupportPool) {
            share = round.reservedSupportPool;
        }
        round.reservedSupportPool -= share;
        globalReservedPools -= share;

        withdrawable[msg.sender] += share;
        totalWithdrawable += share;
        emit SupportClaimed(msg.sender, roundId, share);

        if (round.reservedSupportPool == 0) {
            _completeSupportClaims(roundId, round);
        }
    }

    /// @notice Sweep unclaimed supporter funds to devAddress after supportClaimDeadline.
    function sweepUnclaimedSupport(
        uint256 roundId
    ) external nonReentrant whenNotPaused validRound(roundId) {
        RoundData storage round = rounds[roundId];
        if (round.state != RoundState.SUPPORT_CLAIM_PERIOD)
            revert InvalidRoundState();
        if (block.timestamp <= round.supportClaimDeadline)
            revert SupportWindowActive();
        if (round.supportClaimFinalized) revert SupportClaimsFinalized();

        uint256 remaining = round.reservedSupportPool;
        if (remaining > 0) {
            round.reservedSupportPool = 0;
            globalReservedPools -= remaining;
            withdrawable[devAddress] += remaining;
            totalWithdrawable += remaining;
        }
        emit SupportUnclaimedSwept(roundId, remaining, devAddress);
        _completeSupportClaims(roundId, round);
    }

    // =========================================================================
    // Round progression
    // =========================================================================

    // The next round starts inside the VRF callback.
    // WrongRound and SupportClaimsNotYetFinalized errors retained for ABI compat.

    /// @dev Increments currentRound, rolls carry-over into the new pool
    ///      (accounting only — ETH already held by this contract), and emits events.
    function _startNextRoundInternal(bool autoStarted) internal {
        uint256 prev = currentRound;
        currentRound++;
        rounds[currentRound].startTime = block.timestamp;
        rounds[currentRound].state = RoundState.DONATING;

        if (carryOverPool > 0) {
            uint256 rolled = carryOverPool;
            carryOverPool = 0;
            rounds[currentRound].totalDonations += rolled;
            rounds[currentRound].carryOverApplied = rolled;
            emit CarryOverRolled(currentRound, rolled);
        }

        emit RoundStarted(currentRound, block.timestamp);
        if (autoStarted) emit RoundAutoStarted(currentRound, prev);
    }

    // =========================================================================
    // Optional Merkle claim path
    // =========================================================================

    /// @notice Set a Merkle root for off-chain donation proofs.
    ///         Only callable during SUPPORT_CLAIM_PERIOD before supportClaimDeadline.
    function setSupportMerkleForRound(
        uint256 roundId,
        bytes32 root
    ) external onlyMultisig validRound(roundId) {
        if (rounds[roundId].state != RoundState.SUPPORT_CLAIM_PERIOD)
            revert RoundNotInClaimPeriod();
        if (block.timestamp > rounds[roundId].supportClaimDeadline)
            revert SupportWindowClosed();
        if (donationMerkleSet[roundId]) revert MerkleRootAlreadySet();
        donationMerkleRoot[roundId] = root;
        donationMerkleSet[roundId] = true;
        emit MerkleRootSet(roundId, root);
    }

    /// @notice Claim a supporter share using a Merkle proof.
    ///         Leaf: keccak256(bytes.concat(keccak256(abi.encodePacked(
    ///                   roundId, monkId, donor, units))))
    ///         monkId must equal the selected monk.
    function claimBySupportProof(
        uint256 roundId,
        uint256 monkId,
        uint256 units,
        bytes32[] calldata proof
    ) external nonReentrant whenNotPaused validRound(roundId) {
        RoundData storage round = rounds[roundId];
        if (!donationMerkleSet[roundId]) revert MerkleRootNotSet();
        if (round.state != RoundState.SUPPORT_CLAIM_PERIOD)
            revert RoundNotInClaimPeriod();
        if (block.timestamp > round.supportClaimDeadline)
            revert SupportWindowClosed();
        if (supporterClaimedInRound[roundId][monkId][msg.sender])
            revert AlreadyClaimed();

        if (units == 0) revert ZeroUnits();

        if (monkId != round.selectedMonk) revert WrongSelectedMonk();

        uint256 onChainUnits = donorUnits[roundId][monkId][msg.sender];
        if (units != onChainUnits) revert MerkleUnitsMismatch();

        // Double-hash prevents second-preimage attacks.
        bytes32 leaf = keccak256(
            bytes.concat(
                keccak256(abi.encodePacked(roundId, monkId, msg.sender, units))
            )
        );
        if (!MerkleProof.verify(proof, donationMerkleRoot[roundId], leaf))
            revert InvalidMerkleProof();

        uint256 totalUnits = round.selectedMonkTotalUnits;
        if (totalUnits == 0) revert TotalUnitsMustBePositive();

        uint256 share = (round.supporterPool * units) / totalUnits;

        donorUnits[roundId][monkId][msg.sender] = 0;
        supporterClaimedInRound[roundId][monkId][msg.sender] = true;

        // Cap to remaining reserved pool.
        if (share > round.reservedSupportPool) {
            share = round.reservedSupportPool;
        }
        round.reservedSupportPool -= share;
        globalReservedPools -= share;

        withdrawable[msg.sender] += share;
        totalWithdrawable += share;
        emit SupportClaimed(msg.sender, roundId, share);

        if (round.reservedSupportPool == 0) {
            _completeSupportClaims(roundId, round);
        }
    }

    // =========================================================================
    // Withdrawal
    // =========================================================================

    /// @notice Withdraw the caller’s credited balance.
    ///         No whenNotPaused guard: users can always withdraw earned balances.
    function withdraw() external nonReentrant {
        uint256 amount = withdrawable[msg.sender];
        if (amount == 0) revert NoWithdrawableBalance();
        withdrawable[msg.sender] = 0;

        if (amount > totalWithdrawable) revert AccountingInvariantBroken();
        totalWithdrawable -= amount;
        (bool success, ) = payable(msg.sender).call{value: amount}("");
        if (!success) revert ETHTransferFailed();
        emit Withdrawn(msg.sender, amount);
    }

    /// @notice Migrate the caller’s entire withdrawable balance to a new address.
    ///         No whenNotPaused guard.
    function migrateWithdrawable(address to) external nonReentrant {
        if (to == address(0)) revert ZeroAddress();
        if (to == msg.sender) revert SameAddress();

        if (to == address(this)) revert SameAddress();
        uint256 amount = withdrawable[msg.sender];
        if (amount == 0) revert NoWithdrawableBalance();
        withdrawable[msg.sender] = 0;
        withdrawable[to] += amount;

        emit WithdrawableMigrated(msg.sender, to, amount);
    }

    // =========================================================================
    // Emergency withdrawal
    // =========================================================================

    /// @notice Returns the ETH that is safe to extract without touching committed
    ///         funds. Committed = totalWithdrawable + globalReservedPools +
    ///         carryOverPool + the active round's totalDonations (only while DONATING
    ///         or SELECTION_PENDING) + pendingRefundPool.
    ///
    ///         carryOverPool and pendingRefundPool are intentionally protected:
    ///         they cannot be extracted via emergencyWithdraw(). carryOverPool
    ///         is ETH committed to the next round's carry-over; pendingRefundPool
    ///         is ETH owed to donors in ABORTED rounds awaiting refund. Both are
    ///         included in the reserved sum and therefore excluded from the
    ///         extractable result.
    ///
    ///         Only the active round's totalDonations (still DONATING or
    ///         SELECTION_PENDING) needs protection; settled rounds are
    ///         fully decomposed into globalReservedPools + totalWithdrawable.
    ///
    function availableForEmergency() public view returns (uint256) {
        uint256 bal = address(this).balance;
        // Protect the active donations while it is uncommitted.
        RoundState st = rounds[currentRound].state;
        uint256 activeDonations = (st == RoundState.DONATING ||
            st == RoundState.SELECTION_PENDING)
            ? rounds[currentRound].totalDonations
            : 0;

        uint256 reserved = totalWithdrawable +
            globalReservedPools +
            carryOverPool +
            activeDonations +
            pendingRefundPool +
            pendingDevPool;
        return bal > reserved ? bal - reserved : 0;
    }

    /// @notice Withdraw uncommitted ETH. Amount bounded by availableForEmergency().
    function emergencyWithdraw(
        uint256 amount,
        address payable to
    ) external onlyMultisig {
        if (to == address(0)) revert ZeroAddress();
        uint256 avail = availableForEmergency();
        if (amount > avail) revert ExceedsAvailableBalance();
        (bool ok, ) = to.call{value: amount}("");
        if (!ok) revert ETHTransferFailed();
        emit EmergencyWithdrawn(msg.sender, to, amount);
    }

    // =========================================================================
    // Admin setters
    // =========================================================================

    function setDevAddress(address _dev) external onlyMultisig {
        if (_dev == address(0)) revert ZeroAddress();
        emit DevAddressUpdated(devAddress, _dev);
        devAddress = _dev;
    }

    /// @notice Update the donation unit size.
    function setDonationUnit(uint256 _unit) external onlyMultisig {
        if (_unit == 0) revert UnitMustBePositive();
        if (_unit > MAX_DONATION_UNIT) revert UnitExceedsMaximum();
        if (rounds[currentRound].selectedCount > 0)
            revert DonationsAlreadyReceived();
        donationUnit = _unit;
        emit ConfigurationUpdated(CONFIG_DONATION_UNIT, _unit);
    }

    /// @notice Update the minimum donation units per transaction.
    function setMinDonationUnits(uint256 _min) external onlyMultisig {
        if (_min == 0) revert MinMustBePositive();
        if (rounds[currentRound].selectedCount > 0)
            revert DonationsAlreadyReceived();
        minDonationUnits = _min;
        emit ConfigurationUpdated(CONFIG_MIN_DONATION_UNITS, _min);
    }

    function setClaimWindows(
        uint256 _donorWindow,
        uint256 _ownerWindow
    ) external onlyMultisig {
        if (_donorWindow == 0 || _ownerWindow == 0)
            revert WindowMustBePositive();
        // Cap windows to prevent an overflow when added to block.timestamp.
        if (_donorWindow > MAX_CLAIM_WINDOW || _ownerWindow > MAX_CLAIM_WINDOW)
            revert WindowExceedsMaximum();
        // Only allow changes before any ETH enters the current round.
        if (rounds[currentRound].state != RoundState.DONATING)
            revert RoundAlreadyInProgress();
        if (rounds[currentRound].selectedCount > 0)
            revert DonationsAlreadyReceived();
        supporterClaimWindow = _donorWindow;
        ownerClaimWindow = _ownerWindow;
        emit ConfigurationUpdated(CONFIG_SUPPORT_CLAIM_WINDOW, _donorWindow);
        emit ConfigurationUpdated(CONFIG_OWNER_CLAIM_WINDOW, _ownerWindow);
    }

    /// @notice Update payout percentages.
    ///         Sum must be < BASIS_POINTS so devBp >= 1.
    function setPayoutPercentages(
        uint256 _supportBp,
        uint256 _nftOwnerBp
    ) external onlyMultisig {
        if (_supportBp + _nftOwnerBp >= BASIS_POINTS)
            revert SplitExceedsBasisPoints();
        if (_supportBp == 0) revert SupportShareIsZero();

        if (rounds[currentRound].state != RoundState.DONATING)
            revert RoundAlreadyInProgress();
        if (rounds[currentRound].selectedCount > 0)
            revert DonationsAlreadyReceived();
        supportBp = _supportBp;
        nftOwnerBp = _nftOwnerBp;
        emit ConfigurationUpdated(CONFIG_SUPPORT_BP, _supportBp);
        emit ConfigurationUpdated(CONFIG_NFT_OWNER_BP, _nftOwnerBp);
    }

    /// @notice Update VRF callback parameters.
    function setVRFConfig(
        uint32 _callbackGasLimit,
        uint16 _requestConfirmations
    ) external onlyMultisig {
        if (_callbackGasLimit < 200_000) revert InvalidVRFConfig();
        if (_requestConfirmations == 0) revert InvalidVRFConfig();
        callbackGasLimit = _callbackGasLimit;
        requestConfirmations = _requestConfirmations;
        emit VRFConfigUpdated(
            _callbackGasLimit,
            _requestConfirmations,
            numWords
        );
    }

    /// @notice Update the Chainlink VRF subscription ID.
    function setVRFSubscriptionId(uint256 _subId) external onlyMultisig {
        if (_subId == 0) revert InvalidVRFConfig();
        s_subscriptionId = _subId;
        emit VRFSubscriptionIdUpdated(_subId);
    }

    /// @notice Update the Chainlink VRF key hash (gas lane selector).
    function setKeyHash(bytes32 _keyHash) external onlyMultisig {
        if (_keyHash == bytes32(0)) revert InvalidVRFConfig();
        keyHash = _keyHash;
        emit VRFConfigUpdated(callbackGasLimit, requestConfirmations, numWords);
    }

    /// @notice Update the Chainlink VRF coordinator address.
    function setCoordinator(address _coordinator) external onlyMultisig {
        if (_coordinator == address(0)) revert ZeroAddress();

        if (rounds[currentRound].state == RoundState.SELECTION_PENDING)
            revert RoundAlreadyInProgress();
        s_vrfCoordinator = _coordinator;
        emit VRFConfigUpdated(callbackGasLimit, requestConfirmations, numWords);
    }

    /// @notice Toggle native payment mode for VRF v2.5 requests.
    function setVRFNativePayment(bool _nativePayment) external onlyMultisig {
        vrfNativePayment = _nativePayment;
        emit ConfigurationUpdated(
            CONFIG_VRF_NATIVE_PAYMENT,
            _nativePayment ? 1 : 0
        );
    }

    /// @notice Fast-path emergency pause callable by any active signer.
    function emergencyPause() external onlySigner whenNotPaused {
        _pause();
    }

    function unpause() external onlyMultisig {
        _unpause();
    }

    // =========================================================================
    // View helpers
    // =========================================================================

    function getRound(
        uint256 roundId
    ) external view validRound(roundId) returns (RoundData memory) {
        return rounds[roundId];
    }

    // =========================================================================
    // OApp compatibility — required by LayerZero V2 Endpoint
    // =========================================================================

    /// @notice Returns the OApp version. Required by the LZ Endpoint.
    function oAppVersion()
        external
        pure
        returns (uint64 senderVersion, uint64 receiverVersion)
    {
        return (0, 2);
    }

    /// @notice The Endpoint calls this before delivering the first message on
    ///         a (srcEid, sender) path. Without it the path is "Not Initializable".
    function allowInitializePath(
        Origin calldata _origin
    ) external view returns (bool) {
        return peers[_origin.srcEid] == _origin.sender;
    }

    /// @notice Nonce ordering hint. 0 = no strict ordering at the OApp level.
    function nextNonce(
        uint32 /* _srcEid */,
        bytes32 /* _sender */
    ) external pure returns (uint64) {
        return 0;
    }

    /// @notice Required by IOAppReceiver for compose-message compatibility.
    function isComposeMsgSender(
        Origin calldata /* _origin */,
        bytes calldata /* _message */,
        address _sender
    ) external view returns (bool) {
        return _sender == address(this);
    }

    /// @notice Update the delegate registered on the LayerZero Endpoint.
    function setLzDelegate(address _delegate) external onlyMultisig {
        if (_delegate == address(0)) revert ZeroAddress();
        lzEndpoint.setDelegate(_delegate);
    }

    // =========================================================================
    // Reject raw ETH
    // =========================================================================

    receive() external payable {
        revert DirectETHNotAccepted();
    }
    fallback() external payable {
        revert DirectETHNotAccepted();
    }
}
