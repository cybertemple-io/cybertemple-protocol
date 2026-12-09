// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

import "../../contracts/interfaces/ILayerZeroEndpointV2.sol";

/// @notice Full mock LayerZero V2 endpoint for L1 integration tests.
///         Supports send(), quote(), deliver via relayLastMessage(), and skip().
contract MockLayerZeroEndpointV2Full {
    struct SentMessage {
        address sender;
        uint32 dstEid;
        bytes32 receiver;
        bytes message;
        bytes options;
        bool payInLzToken;
        address refundAddress;
        uint256 value;
    }

    uint256 public nativeFee = 0.01 ether;
    uint256 public lzTokenFee;

    bool public skipCalled;
    uint32 public lastSkipSrcEid;
    bytes32 public lastSkipSender;
    uint64 public lastSkipNonce;
    mapping(address => address) public delegates;

    SentMessage public lastMessage;
    uint64 public nextRelayNonce = 1;
    uint64 public nextGuid = 1;

    event MessageSent(
        address indexed sender,
        uint32 indexed dstEid,
        bytes32 receiver,
        bytes message,
        uint256 value
    );

    function setFees(uint256 newNativeFee, uint256 newLzTokenFee) external {
        nativeFee = newNativeFee;
        lzTokenFee = newLzTokenFee;
    }

    function setDelegate(address _delegate) external {
        delegates[msg.sender] = _delegate;
    }

    function quote(
        MessagingParams calldata,
        address
    ) external view returns (MessagingFee memory) {
        return MessagingFee({nativeFee: nativeFee, lzTokenFee: lzTokenFee});
    }

    function send(
        MessagingParams calldata _params,
        address _refundAddress
    ) external payable returns (MessagingReceipt memory receipt) {
        lastMessage = SentMessage({
            sender: msg.sender,
            dstEid: _params.dstEid,
            receiver: _params.receiver,
            message: _params.message,
            options: _params.options,
            payInLzToken: _params.payInLzToken,
            refundAddress: _refundAddress,
            value: msg.value
        });

        receipt.guid = bytes32(uint256(nextGuid++));
        receipt.nonce = nextRelayNonce;
        receipt.fee = MessagingFee({nativeFee: msg.value, lzTokenFee: 0});

        emit MessageSent(
            msg.sender,
            _params.dstEid,
            _params.receiver,
            _params.message,
            msg.value
        );
    }

    function skip(
        address,
        uint32 _srcEid,
        bytes32 _sender,
        uint64 _nonce
    ) external {
        skipCalled = true;
        lastSkipSrcEid = _srcEid;
        lastSkipSender = _sender;
        lastSkipNonce = _nonce;
    }

    function clear(
        address,
        Origin calldata,
        bytes32,
        bytes calldata
    ) external {
        // no-op for tests
    }

    /// @notice Relay the last sent message to a receiver on a given source EID.
    ///         The sender of the last message becomes the origin.sender (padded to bytes32).
    function relayLastMessage(address receiver, uint32 srcEid) external {
        bytes32 senderBytes32 = bytes32(uint256(uint160(lastMessage.sender)));
        Origin memory origin = Origin({
            srcEid: srcEid,
            sender: senderBytes32,
            nonce: nextRelayNonce
        });
        ILayerZeroReceiver(receiver).lzReceive(
            origin,
            bytes32(0), // guid
            lastMessage.message,
            address(0), // executor
            ""          // extraData
        );
        nextRelayNonce++;
    }

    function deliver(
        address receiver,
        uint32 srcEid,
        bytes32 sender,
        uint64 nonce,
        bytes calldata message
    ) external {
        Origin memory origin = Origin({
            srcEid: srcEid,
            sender: sender,
            nonce: nonce
        });
        ILayerZeroReceiver(receiver).lzReceive(
            origin,
            bytes32(0), // guid
            message,
            address(0), // executor
            ""          // extraData
        );
    }

    // ── Accessors for test assertions ──

    function getLastMessageSender() external view returns (address) {
        return lastMessage.sender;
    }

    function getLastMessageReceiver() external view returns (bytes32) {
        return lastMessage.receiver;
    }

    function getLastMessagePayload() external view returns (bytes memory) {
        return lastMessage.message;
    }

    function getLastMessageRefundAddress() external view returns (address) {
        return lastMessage.refundAddress;
    }

    function getLastMessageOptions() external view returns (bytes memory) {
        return lastMessage.options;
    }

    function getLastMessageValue() external view returns (uint256) {
        return lastMessage.value;
    }
}
