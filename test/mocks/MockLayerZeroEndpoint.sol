// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

import "../../contracts/interfaces/ILayerZeroEndpointV2.sol";

/// @notice Simple mock LayerZero V2 endpoint for MonkTestBase (L2 receive-only tests).
///         Supports deliver() to simulate inbound messages and skip() for channel recovery.
contract MockLayerZeroEndpointV2 {
    uint32 public lastSkipSrcEid;
    bytes32 public lastSkipSender;
    uint64 public lastSkipNonce;
    bool public skipCalled;
    mapping(address => address) public delegates;

    function setDelegate(address _delegate) external {
        delegates[msg.sender] = _delegate;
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

    /// @notice Deliver a message to a receiver OApp, simulating LZ v2 inbound delivery.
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
}
