// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

/// @notice Minimal LayerZero v2 types and interfaces used by this project.
///         Only the subset needed by CyberTempleDonations and MonkOwnerSyncL1V2
///         is declared here; a full integration would import from
///         @layerzerolabs/oapp-evm.

/// @dev Origin metadata delivered alongside every inbound message.
struct Origin {
    uint32 srcEid;   // Endpoint-ID of the source chain
    bytes32 sender;  // OApp address on the source chain (left-padded to 32 bytes)
    uint64 nonce;    // Per-path sequential nonce
}

/// @dev Fee quote returned by the endpoint.
struct MessagingFee {
    uint256 nativeFee;
    uint256 lzTokenFee;
}

/// @dev Receipt returned after a successful send().
struct MessagingReceipt {
    bytes32 guid;
    uint64 nonce;
    MessagingFee fee;
}

/// @dev Parameters passed to endpoint.send().
struct MessagingParams {
    uint32 dstEid;
    bytes32 receiver;
    bytes message;
    bytes options;
    bool payInLzToken;
}

/// @notice Minimal LayerZero V2 endpoint — send side.
interface ILayerZeroEndpointV2Send {
    function send(
        MessagingParams calldata _params,
        address _refundAddress
    ) external payable returns (MessagingReceipt memory);

    function quote(
        MessagingParams calldata _params,
        address _sender
    ) external view returns (MessagingFee memory);
}

/// @notice Minimal LayerZero V2 endpoint — receive side.
///         The endpoint calls lzReceive() on the destination OApp.
interface ILayerZeroEndpointV2Receive {
    /// @notice Skip (discard) a specific inbound nonce so the channel can resume.
    ///         Replaces v1's forceResumeReceive().
    function skip(
        address _oapp,
        uint32 _srcEid,
        bytes32 _sender,
        uint64 _nonce
    ) external;

    /// @notice Clear a payload hash to mark a message as consumed without executing.
    function clear(
        address _oapp,
        Origin calldata _origin,
        bytes32 _guid,
        bytes calldata _message
    ) external;
}

/// @notice Combined endpoint interface used by this project.
interface ILayerZeroEndpointV2 is ILayerZeroEndpointV2Send, ILayerZeroEndpointV2Receive {
    /// @notice Register a delegate that can configure OApp settings on the endpoint.
    function setDelegate(address _delegate) external;
}

/// @notice Interface an OApp must implement to receive messages from the V2 endpoint.
interface ILayerZeroReceiver {
    function lzReceive(
        Origin calldata _origin,
        bytes32 _guid,
        bytes calldata _message,
        address _executor,
        bytes calldata _extraData
    ) external payable;

    function allowInitializePath(
        Origin calldata _origin
    ) external view returns (bool);

    function nextNonce(
        uint32 _srcEid,
        bytes32 _sender
    ) external view returns (uint64 nonce);
}
