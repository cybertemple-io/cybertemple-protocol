// SPDX-License-Identifier: MIT
pragma solidity ^0.8.34;

import "../utils/MonkTestBase.sol";

contract MonkDonationsCheatcodesTest is MonkTestBase {
    function test_CheatcodeSnapshotAndRevertState() public {
        uint256 snapshot = vm.snapshotState();

        _donate(donorA, 1, 3);
        assertEq(_roundTotalDonations(1), 0.03 ether, "pot after donate");

        bool reverted = vm.revertToState(snapshot);
        assertTrue(reverted, "snapshot revert");
        assertEq(_roundTotalDonations(1), 0, "pot restored");
        assertEq(_roundTotalUnits(1), 0, "units restored");
    }

    function test_CheatcodeRecordLogsCapturesSelectionFulfilled() public {
        uint256 requestId = _fillAllMonks(1, 1, 0);

        vm.recordLogs();
        _fulfillWinner(requestId, 1);
        Vm.Log[] memory logs = vm.getRecordedLogs();

        bytes32 winnerFulfilledSig =
            keccak256(
                "SelectionFulfilled(uint256,uint256,uint256,uint256,uint256,uint256,uint256,uint256)"
            );

        bool found;
        for (uint256 i = 0; i < logs.length; ++i) {
            if (logs[i].topics.length > 0 && logs[i].topics[0] == winnerFulfilledSig) {
                found = true;
                break;
            }
        }

        assertTrue(found, "SelectionFulfilled should be recorded");
    }

    function test_CheatcodeWarpAdvancesPastDonorDeadline() public {
        (uint256 roundId, ) = _prepareRoundWithOwnerSync(1, 1, 0);

        vm.warp(_roundSupportClaimDeadline(roundId) + 1);
        vm.prank(donorA);
        vm.expectRevert(
            abi.encodeWithSelector(
                CyberTempleDonations.SupportWindowClosed.selector
            )
        );
        donations.supporterClaim(roundId);
    }
}
