// SPDX-License-Identifier: MIT
pragma solidity ^0.8.34;

import "../utils/MonkTestBase.sol";

contract MonkDonationsEventsTest is MonkTestBase {
    event DonationReceived(
        uint256 indexed roundId,
        address indexed donor,
        uint256 monkId,
        uint256 units,
        uint256 amountWei
    );

    event RoundAborted(uint256 indexed roundId, uint256 refundablePot);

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

    bytes32 internal constant OWNER_SYNCED_SIG =
        keccak256("OwnerSynced(uint256,uint256,address,uint256)");
    bytes32 internal constant TOKEN_OWNER_MIRROR_UPDATED_SIG =
        keccak256("TokenOwnerMirrorUpdated(uint256,address,uint256)");
    bytes32 internal constant ROUND_ABORTED_SIG =
        keccak256("RoundAborted(uint256,uint256)");

    function test_Event_DonationReceived() public {
        vm.expectEmit(true, true, false, true, address(donations));
        emit DonationReceived(1, donorA, 5, 2, 0.02 ether);

        _donate(donorA, 5, 2);
    }

    function test_Event_OwnerSynced() public {
        uint256 requestId = _fillAllMonks(1, 1, 0);
        _fulfillWinner(requestId, 1);

        vm.recordLogs();
        _deliverOwnerSync(1, 1, nftOwner, 1);

        Vm.Log[] memory logs = vm.getRecordedLogs();
        bool found;
        for (uint256 i = 0; i < logs.length; ++i) {
            if (
                logs[i].emitter == address(donations) &&
                logs[i].topics.length > 0 &&
                logs[i].topics[0] == OWNER_SYNCED_SIG
            ) {
                found = true;
                break;
            }
        }

        assertTrue(found, "OwnerSynced event should be emitted");
    }

    function test_Event_TokenOwnerMirrorUpdated() public {
        vm.recordLogs();
        _deliverTokenOwnerMirror(1, nftOwner, 1);

        Vm.Log[] memory logs = vm.getRecordedLogs();
        bool found;
        for (uint256 i = 0; i < logs.length; ++i) {
            if (
                logs[i].emitter == address(donations) &&
                logs[i].topics.length > 0 &&
                logs[i].topics[0] == TOKEN_OWNER_MIRROR_UPDATED_SIG
            ) {
                found = true;
                break;
            }
        }

        assertTrue(found, "TokenOwnerMirrorUpdated event should be emitted");
    }

    function test_Event_RoundAborted() public {
        _fillAllMonks(1, 1, 0);

        vm.warp(block.timestamp + donations.SIGNER_ABORT_TIMEOUT() + 1);
        vm.recordLogs();
        vm.prank(signer1);
        donations.signerAbortStuckRound(1);

        Vm.Log[] memory logs = vm.getRecordedLogs();
        bool found;
        for (uint256 i = 0; i < logs.length; ++i) {
            if (
                logs[i].emitter == address(donations) &&
                logs[i].topics.length > 0 &&
                logs[i].topics[0] == ROUND_ABORTED_SIG
            ) {
                found = true;
                break;
            }
        }

        assertTrue(found, "RoundAborted event should be emitted");
    }
}
