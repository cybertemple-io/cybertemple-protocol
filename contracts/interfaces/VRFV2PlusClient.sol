// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

/// @notice Chainlink VRF v2.5 client helper library.
///         Builds the request struct expected by the v2.5 coordinator.
library VRFV2PlusClient {
    /// @dev Extra arguments for a VRF v2.5 request.
    struct ExtraArgsV1 {
        bool nativePayment; // true = pay in native token; false = pay in LINK
    }

    /// @dev Request parameters for requestRandomWords().
    struct RandomWordsRequest {
        bytes32 keyHash;
        uint256 subId;
        uint16 requestConfirmations;
        uint32 callbackGasLimit;
        uint32 numWords;
        bytes extraArgs;
    }

    /// @dev Tag identifying the ExtraArgsV1 encoding version.
    bytes4 private constant EXTRA_ARGS_V1_TAG = bytes4(keccak256("VRF ExtraArgsV1"));

    /// @notice ABI-encode ExtraArgsV1 with a version tag for forward compatibility.
    function _argsToBytes(
        ExtraArgsV1 memory extraArgs
    ) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(EXTRA_ARGS_V1_TAG, extraArgs);
    }
}

/// @notice Minimal VRF v2.5 coordinator interface.
interface IVRFCoordinatorV2Plus {
    function requestRandomWords(
        VRFV2PlusClient.RandomWordsRequest calldata req
    ) external returns (uint256 requestId);
}
