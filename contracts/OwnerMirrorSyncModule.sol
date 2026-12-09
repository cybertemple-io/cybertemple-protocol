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

import {
    Initializable as Initializable5
} from "@openzeppelin5/proxy/utils/Initializable.sol";
import {
    UUPSUpgradeable as UUPSUpgradeable5
} from "@openzeppelin5/proxy/utils/UUPSUpgradeable.sol";
import {Address as Address5} from "@openzeppelin5/utils/Address.sol";
import {
    ReentrancyGuard as ReentrancyGuard5
} from "@openzeppelin5/utils/ReentrancyGuard.sol";

import {
    ILayerZeroEndpointV2,
    MessagingFee,
    MessagingParams,
    Origin
} from "./interfaces/ILayerZeroEndpointV2.sol";
import {OptionsBuilder} from "./interfaces/OptionsBuilder.sol";

/// @notice Upgradeable owner-mirror sender used by CyberTemple.
/// @dev Payload format stays compatible with monk2:
///      abi.encode(roundId = 0, tokenId, owner, per-destination sendNonce).
contract OwnerMirrorSyncModule is
    Initializable5,
    UUPSUpgradeable5,
    ReentrancyGuard5
{
    using Address5 for address payable;

    uint256 public constant MAX_SUPPLY = 10000;
    uint256 public constant TOKEN_OWNER_SYNC_ROUND_ID = 0;
    uint256 public constant MIN_SYNC_RECEIVE_GAS = 250_000;

    error NotOwner();
    error NotNft();
    error NotOwnerOrNft();
    error OwnershipTransferNotPending();
    error ZeroAddress();
    error InvalidChainId();
    error InvalidReceiveGas();
    error InvalidTokenId();
    error SyncNotConfigured();
    error InsufficientSyncFee(uint256 provided, uint256 requiredFee);
    error ChainNotSupported(uint32 remoteChainId);
    error DirectETHNotAccepted();

    event OwnershipTransferStarted(
        address indexed previousOwner,
        address indexed pendingOwner
    );
    event OwnershipTransferred(
        address indexed previousOwner,
        address indexed newOwner
    );
    event NftUpdated(address indexed previousNft, address indexed newNft);
    event SyncEndpointUpdated(address indexed endpoint);
    event RemoteChainAdded(
        uint32 indexed remoteChainId,
        bytes32 indexed receiver
    );
    event RemoteChainRemoved(uint32 indexed remoteChainId);
    event RemoteReceiverUpdated(
        uint32 indexed remoteChainId,
        bytes32 indexed newReceiver
    );
    event SyncReceiveGasUpdated(uint256 previousGas, uint256 newGas);
    event SyncDelegateUpdated(address indexed delegate);
    event TokenOwnerSyncSent(
        uint256 indexed tokenId,
        address indexed owner,
        uint32 indexed remoteChainId,
        uint256 sendNonce,
        uint256 nativeFee,
        address refundAddress
    );
    event TokenOwnerSyncFailed(
        uint256 indexed tokenId,
        address indexed owner,
        uint32 indexed remoteChainId,
        uint256 sendNonce,
        uint256 nativeFee,
        address refundAddress
    );

    address public owner;
    address public pendingOwner;
    address public nft;

    ILayerZeroEndpointV2 private _syncEndpoint;
    uint32[] private _remoteChainIds;
    mapping(uint32 => bytes32) private _remoteReceivers;
    mapping(uint32 => uint256) public nextOwnerSyncNonceByChainId;

    uint256 public syncReceiveGas;
    bytes private _cachedSyncOptions;

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner();
        _;
    }

    modifier onlyNft() {
        if (msg.sender != nft) revert NotNft();
        _;
    }

    modifier onlyOwnerOrNft() {
        if (msg.sender != owner && msg.sender != nft) {
            revert NotOwnerOrNft();
        }
        _;
    }

    constructor() {
        _disableInitializers();
    }

    function initialize(
        address initialOwner,
        address nft_
    ) external initializer {
        if (initialOwner == address(0)) revert ZeroAddress();
        if (nft_ == address(0)) revert ZeroAddress();

        owner = initialOwner;
        nft = nft_;
        syncReceiveGas = MIN_SYNC_RECEIVE_GAS;
        _rebuildSyncOptions();

        emit OwnershipTransferred(address(0), initialOwner);
        emit NftUpdated(address(0), nft_);
        emit SyncReceiveGasUpdated(0, MIN_SYNC_RECEIVE_GAS);
    }

    function transferOwnership(address newOwner) external onlyOwner {
        if (newOwner == address(0)) revert ZeroAddress();
        pendingOwner = newOwner;
        emit OwnershipTransferStarted(owner, newOwner);
    }

    function acceptOwnership() external {
        if (msg.sender != pendingOwner) revert OwnershipTransferNotPending();
        address previousOwner = owner;
        owner = pendingOwner;
        pendingOwner = address(0);
        emit OwnershipTransferred(previousOwner, owner);
    }

    function setNft(address newNft) external onlyOwner {
        if (newNft == address(0)) revert ZeroAddress();
        address previousNft = nft;
        nft = newNft;
        emit NftUpdated(previousNft, newNft);
    }

    function syncEndpoint() external view returns (address) {
        return address(_syncEndpoint);
    }

    function remoteChainIds(uint256 index) external view returns (uint32) {
        return _remoteChainIds[index];
    }

    function remoteReceivers(
        uint32 remoteChainId
    ) external view returns (bytes32) {
        return _remoteReceivers[remoteChainId];
    }

    function nextOwnerSyncNonce() external view returns (uint256) {
        if (_remoteChainIds.length == 0) {
            return 1;
        }
        return _nextNonce(_remoteChainIds[0]);
    }

    function setSyncEndpoint(address endpoint) external onlyOwnerOrNft {
        if (endpoint == address(0)) revert ZeroAddress();
        _syncEndpoint = ILayerZeroEndpointV2(endpoint);
        _syncEndpoint.setDelegate(owner);
        emit SyncEndpointUpdated(endpoint);
    }

    function addRemoteChain(
        uint32 remoteChainId,
        bytes32 receiver
    ) external onlyOwnerOrNft {
        _addOrUpdateRemoteChain(remoteChainId, receiver);
    }

    function addRemoteChainAsAddress(
        uint32 remoteChainId,
        address receiver
    ) external onlyOwnerOrNft {
        if (receiver == address(0)) revert ZeroAddress();
        _addOrUpdateRemoteChain(
            remoteChainId,
            bytes32(uint256(uint160(receiver)))
        );
    }

    function removeRemoteChain(uint32 remoteChainId) external onlyOwnerOrNft {
        if (_remoteReceivers[remoteChainId] == bytes32(0)) {
            revert ChainNotSupported(remoteChainId);
        }
        delete _remoteReceivers[remoteChainId];
        // Retain nextOwnerSyncNonceByChainId[remoteChainId] so re-adding this
        // chain continues with a monotonically increasing LayerZero payload nonce.

        uint256 len = _remoteChainIds.length;
        for (uint256 i = 0; i < len; i++) {
            if (_remoteChainIds[i] == remoteChainId) {
                _remoteChainIds[i] = _remoteChainIds[len - 1];
                _remoteChainIds.pop();
                break;
            }
        }
        emit RemoteChainRemoved(remoteChainId);
    }

    function getRemoteChainIds() external view returns (uint32[] memory) {
        return _remoteChainIds;
    }

    function getRemoteChainCount() external view returns (uint256) {
        return _remoteChainIds.length;
    }

    function setSyncReceiveGas(uint256 newGas) external onlyOwnerOrNft {
        if (newGas < MIN_SYNC_RECEIVE_GAS) revert InvalidReceiveGas();
        uint256 previousGas = syncReceiveGas;
        syncReceiveGas = newGas;
        _rebuildSyncOptions();
        emit SyncReceiveGasUpdated(previousGas, newGas);
    }

    function setSyncDelegate(address delegate) external onlyOwnerOrNft {
        if (delegate == address(0)) revert ZeroAddress();
        _requireSyncConfigured();
        _syncEndpoint.setDelegate(delegate);
        emit SyncDelegateUpdated(delegate);
    }

    function syncOptions() public view returns (bytes memory) {
        _requireSyncConfigured();
        return _cachedSyncOptions;
    }

    function previewOwnerSync(
        uint256 tokenId,
        address tokenOwner
    )
        public
        view
        returns (
            uint256 sendNonce,
            bytes32 payloadHash,
            uint256 nativeFee,
            uint256 zroFee
        )
    {
        _requireSyncConfigured();
        if (tokenId == 0 || tokenId > MAX_SUPPLY) revert InvalidTokenId();

        sendNonce = _nextNonce(_remoteChainIds[0]);
        bytes memory options = _cachedSyncOptions;
        uint256 totalNativeFee;
        uint256 totalZroFee;

        for (uint256 i = 0; i < _remoteChainIds.length; i++) {
            uint32 remoteChainId = _remoteChainIds[i];
            bytes memory payload = abi.encode(
                TOKEN_OWNER_SYNC_ROUND_ID,
                tokenId,
                tokenOwner,
                _nextNonce(remoteChainId)
            );

            MessagingFee memory fee = _syncEndpoint.quote(
                MessagingParams({
                    dstEid: remoteChainId,
                    receiver: _remoteReceivers[remoteChainId],
                    message: payload,
                    options: options,
                    payInLzToken: false
                }),
                address(this)
            );
            totalNativeFee += fee.nativeFee;
            totalZroFee += fee.lzTokenFee;
        }

        nativeFee = totalNativeFee;
        zroFee = totalZroFee;
        payloadHash = bytes32(0);
    }

    function syncOwner(
        uint256 tokenId,
        address tokenOwner,
        address payable refundAddress
    ) external payable onlyNft nonReentrant returns (uint256 spentNativeFee) {
        (, , uint256 requiredNativeFee, ) = previewOwnerSync(
            tokenId,
            tokenOwner
        );
        if (msg.value < requiredNativeFee) {
            revert InsufficientSyncFee(msg.value, requiredNativeFee);
        }

        address payable effectiveRefundAddress = refundAddress == address(0)
            ? payable(msg.sender)
            : refundAddress;

        bytes memory options = _cachedSyncOptions;
        for (uint256 i = 0; i < _remoteChainIds.length; i++) {
            uint32 remoteChainId = _remoteChainIds[i];
            uint256 sendNonce = _nextNonce(remoteChainId);
            bytes memory payload = abi.encode(
                TOKEN_OWNER_SYNC_ROUND_ID,
                tokenId,
                tokenOwner,
                sendNonce
            );

            MessagingParams memory params = MessagingParams({
                dstEid: remoteChainId,
                receiver: _remoteReceivers[remoteChainId],
                message: payload,
                options: options,
                payInLzToken: false
            });

            MessagingFee memory fee = _syncEndpoint.quote(
                params,
                address(this)
            );

            try
                _syncEndpoint.send{value: fee.nativeFee}(
                    params,
                    effectiveRefundAddress
                )
            {
                spentNativeFee += fee.nativeFee;
                nextOwnerSyncNonceByChainId[remoteChainId] = sendNonce + 1;
                emit TokenOwnerSyncSent(
                    tokenId,
                    tokenOwner,
                    remoteChainId,
                    sendNonce,
                    fee.nativeFee,
                    effectiveRefundAddress
                );
            } catch {
                emit TokenOwnerSyncFailed(
                    tokenId,
                    tokenOwner,
                    remoteChainId,
                    sendNonce,
                    fee.nativeFee,
                    effectiveRefundAddress
                );
            }
        }

        uint256 refundAmount = msg.value - spentNativeFee;
        if (refundAmount > 0) {
            effectiveRefundAddress.sendValue(refundAmount);
        }
    }

    function oAppVersion()
        external
        pure
        returns (uint64 senderVersion, uint64 receiverVersion)
    {
        return (1, 0);
    }

    function allowInitializePath(
        Origin calldata origin
    ) external view returns (bool) {
        bytes32 registeredReceiver = _remoteReceivers[origin.srcEid];
        return
            registeredReceiver != bytes32(0) &&
            origin.sender == registeredReceiver;
    }

    function nextNonce(uint32, bytes32) external pure returns (uint64) {
        return 0;
    }

    function _addOrUpdateRemoteChain(
        uint32 remoteChainId,
        bytes32 receiver
    ) internal {
        if (remoteChainId == 0) revert InvalidChainId();
        if (receiver == bytes32(0)) revert ZeroAddress();

        if (_remoteReceivers[remoteChainId] == bytes32(0)) {
            _remoteChainIds.push(remoteChainId);
            if (nextOwnerSyncNonceByChainId[remoteChainId] == 0) {
                nextOwnerSyncNonceByChainId[remoteChainId] = 1;
            }
            _remoteReceivers[remoteChainId] = receiver;
            emit RemoteChainAdded(remoteChainId, receiver);
        } else {
            _remoteReceivers[remoteChainId] = receiver;
            emit RemoteReceiverUpdated(remoteChainId, receiver);
        }
    }

    function _nextNonce(uint32 remoteChainId) internal view returns (uint256) {
        uint256 nonce = nextOwnerSyncNonceByChainId[remoteChainId];
        return nonce == 0 ? 1 : nonce;
    }

    function _rebuildSyncOptions() internal {
        _cachedSyncOptions = OptionsBuilder.addExecutorLzReceiveOption(
            OptionsBuilder.newOptions(),
            uint128(syncReceiveGas),
            0
        );
    }

    function _requireSyncConfigured() internal view {
        if (
            address(_syncEndpoint) == address(0) || _remoteChainIds.length == 0
        ) {
            revert SyncNotConfigured();
        }
        if (syncReceiveGas < MIN_SYNC_RECEIVE_GAS) revert InvalidReceiveGas();
    }

    function _authorizeUpgrade(address) internal override onlyOwner {}

    receive() external payable {
        revert DirectETHNotAccepted();
    }

    fallback() external payable {
        revert DirectETHNotAccepted();
    }
}
