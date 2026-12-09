// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

/// @notice Minimal Chainlink VRF v2.5 consumer base contract.
///         Replaces VRFConsumerBaseV2 for the v2→v2.5 migration.
///         Only the subset required by CyberTempleDonations is implemented.
abstract contract VRFConsumerBaseV2Plus {
    error OnlyCoordinatorCanFulfill(address have, address want);

    /// @dev The VRF coordinator address. Mutable so it can be updated post-deployment.
    address public s_vrfCoordinator;

    /// @param _vrfCoordinator  Address of the VRF v2.5 coordinator contract.
    constructor(address _vrfCoordinator) {
        s_vrfCoordinator = _vrfCoordinator;
    }

    /// @notice Callback delivered by the coordinator after VRF proof verification.
    ///         Subclasses implement this to consume the random words.
    /// @dev    Note: v2.5 uses `calldata` for the array (v2 used `memory`).
    function fulfillRandomWords(
        uint256 requestId,
        uint256[] calldata randomWords
    ) internal virtual;

    /// @notice Entry point called by the coordinator. Validates msg.sender before
    ///         forwarding to the subclass implementation.
    function rawFulfillRandomWords(
        uint256 requestId,
        uint256[] calldata randomWords
    ) external {
        if (msg.sender != s_vrfCoordinator) {
            revert OnlyCoordinatorCanFulfill(msg.sender, s_vrfCoordinator);
        }
        fulfillRandomWords(requestId, randomWords);
    }
}
