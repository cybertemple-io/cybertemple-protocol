// SPDX-License-Identifier: MIT
pragma solidity ^0.8.34;

import "../utils/MonkTestBase.sol";

contract MonkDonationsDonationsClaimsUnitTest is MonkTestBase {
    function test_DonateUpdatesRoundAccounting() public {
        _donate(donorA, 5, 3);

        assertEq(_roundTotalDonations(1), 0.03 ether, "pot");
        assertEq(_roundTotalUnits(1), 3, "units");
        assertEq(_roundSelectedCount(1), 1, "selected count");
        assertEq(_monkUnits(1, 5), 3, "monk units");
        assertEq(_donorUnits(1, 5, donorA), 3, "donor units");
        assertEq(donations.totalDonated(donorA), 0.03 ether, "lifetime donated");
    }

    function test_DonateBatchForRoundCreditsOnlyTheExpectedRound() public {
        CyberTempleDonations.DonationEntry[] memory entries = new CyberTempleDonations.DonationEntry[](1);
        entries[0] = CyberTempleDonations.DonationEntry({monkId: 5, units: 1});
        uint256 amount = donations.donationUnit();
        uint256 expectedRound = donations.currentRound();
        _fulfillWinner(_fillAllMonks(1, 0, 1), 1);
        uint256 round = donations.currentRound();
        assertEq(round, expectedRound + 1, "round advanced while the donation was pending");
        uint256 balance = donorA.balance;

        vm.prank(donorA);
        vm.expectRevert(abi.encodeWithSelector(CyberTempleDonations.DonationRoundChanged.selector, expectedRound, round));
        donations.donateBatchForRound{value: amount}(expectedRound, entries);
        assertEq(donorA.balance, balance, "donation value returned");
        assertEq(_roundSelectedCount(round), 0, "round untouched");
        assertEq(donations.totalDonated(donorA), 0, "no credit on round mismatch");

        vm.prank(donorA);
        donations.donateBatchForRound{value: amount}(round, entries);
        assertEq(_roundTotalDonations(round), amount, "pot");
        assertEq(_donorUnits(round, 5, donorA), 1, "donor units");
    }

    function test_DonateBatchRevertsOnPaymentMismatch() public {
        CyberTempleDonations.DonationEntry[] memory entries = new CyberTempleDonations.DonationEntry[](2);
        entries[0] = CyberTempleDonations.DonationEntry({monkId: 1, units: 1});
        entries[1] = CyberTempleDonations.DonationEntry({monkId: 2, units: 1});

        bytes memory callData = abi.encodeWithSelector(donations.donateBatch.selector, entries);
        vm.prank(donorA);
        (bool ok, bytes memory revertData) = address(donations).call{value: donations.donationUnit()}(callData);
        revertData;

        assertFalse(ok, "underpaid batch must revert");
        assertEq(_roundTotalDonations(1), 0, "pot unchanged");
        assertEq(_roundTotalUnits(1), 0, "units unchanged");
    }

    function test_DonateBatchRevertsBatchTooLarge() public {
        CyberTempleDonations.DonationEntry[] memory entries = new CyberTempleDonations.DonationEntry[](101);
        for (uint256 i = 0; i < 101; i++) {
            entries[i] = CyberTempleDonations.DonationEntry({monkId: 1, units: 1});
        }
        uint256 val = 101 * donations.donationUnit();
        vm.expectRevert(abi.encodeWithSelector(CyberTempleDonations.BatchTooLarge.selector));
        donations.donateBatch{value: val}(entries);
    }

    function test_DonorRefundBatchRevertsBatchTooLarge() public {
        uint256[] memory monks = new uint256[](101);
        vm.expectRevert(abi.encodeWithSelector(CyberTempleDonations.BatchTooLarge.selector));
        donations.supportRefundBatch(1, monks);
    }

    function test_FillingAllMonksTriggersVRFRequest() public {
        uint256 requestId = _fillAllMonks(1, 1, 0);

        assertEq(requestId, 1, "first request id");
        assertEq(
            uint256(_roundState(1)),
            uint256(CyberTempleDonations.RoundState.SELECTION_PENDING),
            "state after final donation"
        );
        assertEq(donations.requestIdToRoundId(requestId), 1, "request round id");
        assertTrue(donations.requestRegistered(requestId), "request registered");
    }

    function test_MixedBatchTopUpAndFinalUndonatedMonkTriggersVRF() public {
        uint256 finalMonkId = donations.MAX_MONK_ID();
        _donateBatchRange(donorC, 1, finalMonkId, finalMonkId);

        assertEq(
            _roundSelectedCount(1),
            finalMonkId - 1,
            "one undonated monk remains"
        );

        CyberTempleDonations.DonationEntry[]
            memory entries = new CyberTempleDonations.DonationEntry[](2);
        entries[0] = CyberTempleDonations.DonationEntry({
            monkId: 1,
            units: 1
        });
        entries[1] = CyberTempleDonations.DonationEntry({
            monkId: finalMonkId,
            units: 1
        });

        uint256 unit = donations.donationUnit();
        vm.prank(donorA);
        donations.donateBatch{value: 2 * unit}(entries);

        uint256 requestId = vrf.lastRequestId();
        assertEq(requestId, 1, "mixed batch creates one VRF request");
        assertEq(
            uint256(_roundState(1)),
            uint256(CyberTempleDonations.RoundState.SELECTION_PENDING),
            "round enters VRF pending state"
        );
        assertEq(_roundSelectedCount(1), finalMonkId, "all monks covered");
        assertEq(_monkUnits(1, 1), 2, "donated monk receives a top-up");
        assertEq(_monkUnits(1, finalMonkId), 1, "final monk receives its first unit");
    }

    function test_DonorClaimsCreditExactSharesAndResidualCanBeSwept() public {
        (uint256 roundId,) = _prepareRoundWithOwnerSync(1, 2, 5);

        uint256 supportPool = _roundSupporterPool(roundId);
        uint256 donorAShare = (supportPool * 2) / 7;
        uint256 donorBShare = (supportPool * 5) / 7;

        vm.prank(donorA);
        donations.supporterClaim(roundId);
        vm.prank(donorB);
        donations.supporterClaim(roundId);

        assertEq(donations.withdrawable(donorA), donorAShare, "donorA share");
        assertEq(donations.withdrawable(donorB), donorBShare, "donorB share");
        assertGt(_roundReservedSupportPool(roundId), 0, "residual should remain for sweep");

        vm.warp(_roundSupportClaimDeadline(roundId) + 1);
        vm.prank(donorC);
        donations.sweepUnclaimedSupport(roundId);

        assertEq(uint256(_roundState(roundId)), uint256(CyberTempleDonations.RoundState.FINALIZED), "round finalized");
        assertTrue(_roundSupportClaimFinalized(roundId), "claim finalized flag");
    }

    function test_MerkleClaimRequiresExactUnitsAfterFix() public {
        (uint256 roundId,) = _prepareRoundWithOwnerSync(1, 1, 0);

        bytes32 wrongLeaf =
            keccak256(bytes.concat(keccak256(abi.encodePacked(roundId, uint256(1), donorA, uint256(2)))));

        _executeMultisig(abi.encodeWithSelector(donations.setSupportMerkleForRound.selector, roundId, wrongLeaf));

        bytes32[] memory emptyProof = new bytes32[](0);
        vm.prank(donorA);
        vm.expectRevert(abi.encodeWithSelector(CyberTempleDonations.MerkleUnitsMismatch.selector));
        donations.claimBySupportProof(roundId, 1, 2, emptyProof);
    }

    function test_NftOwnerFallbackRedirectsPoolAfterDeadline() public {
        uint256 requestId = _fillAllMonks(1, 1, 0);
        _fulfillWinner(requestId, 1);

        uint256 roundId = 1;
        vm.warp(_roundNftOwnerClaimDeadline(roundId) + 1);

        vm.prank(beneficiary);
        donations.nftOwnerFallback(roundId, beneficiary);

        assertEq(_roundNftOwnerAddress(roundId), beneficiary, "fallback recipient");
        assertEq(
            uint256(_roundState(roundId)),
            uint256(CyberTempleDonations.RoundState.SUPPORT_CLAIM_PERIOD),
            "support state retained"
        );
        assertGt(donations.withdrawable(beneficiary), 0, "beneficiary credited");
    }

    function test_SupporterCanClaimBeforeOwnerSync() public {
        uint256 requestId = _fillAllMonks(1, 1, 0);
        _fulfillWinner(requestId, 1);

        assertEq(
            uint256(_roundState(1)),
            uint256(CyberTempleDonations.RoundState.SUPPORT_CLAIM_PERIOD),
            "support claim opens immediately"
        );
        assertFalse(_roundNftOwnerSynced(1), "owner still pending");

        vm.prank(donorA);
        donations.supporterClaim(1);

        assertGt(donations.withdrawable(donorA), 0, "donor credited");
        assertTrue(_roundSupportClaimFinalized(1), "support finalized");
        assertEq(
            uint256(_roundState(1)),
            uint256(CyberTempleDonations.RoundState.AWAITING_OWNER_SYNC),
            "only owner sync remains"
        );

        _deliverOwnerSync(1, 1, nftOwner, 1);

        assertEq(
            uint256(_roundState(1)),
            uint256(CyberTempleDonations.RoundState.FINALIZED),
            "round finalized after owner sync"
        );
        assertGt(donations.withdrawable(nftOwner), 0, "owner credited");
    }

    function test_FinalizeRoundWithSyncedOwnerAfterMirrorArrives() public {
        uint256 requestId = _fillAllMonks(1, 1, 0);
        _fulfillWinner(requestId, 1);

        _deliverTokenOwnerMirror(1, nftOwner, 1);
        vm.prank(nftOwner);
        donations.finalizeRoundWithSyncedOwner(1);

        assertEq(_roundNftOwnerAddress(1), nftOwner, "mirrored owner finalized");
        assertEq(
            uint256(_roundState(1)),
            uint256(CyberTempleDonations.RoundState.SUPPORT_CLAIM_PERIOD),
            "claim period opened"
        );
        assertGt(donations.withdrawable(nftOwner), 0, "owner credited");
    }

    function test_DonorRefundBatchAfterSignerAbort() public {
        uint256 requestId = _fillAllMonks(1, 1, 0);
        requestId;

        vm.warp(block.timestamp + donations.SIGNER_ABORT_TIMEOUT() + 1);
        vm.prank(signer1);
        donations.signerAbortStuckRound(1);

        uint256[] memory monkIds = new uint256[](1);
        monkIds[0] = 1;

        vm.prank(donorA);
        donations.supportRefundBatch(1, monkIds);

        assertEq(donations.withdrawable(donorA), donations.donationUnit(), "refund amount");
        assertEq(uint256(_roundState(1)), uint256(CyberTempleDonations.RoundState.ABORTED), "aborted state");
    }

    function test_MigrateWithdrawableThenWithdraw() public {
        (uint256 roundId,) = _prepareRoundWithOwnerSync(1, 1, 0);

        vm.prank(donorA);
        donations.supporterClaim(roundId);

        uint256 claimAmount = donations.withdrawable(donorA);
        vm.prank(donorA);
        donations.migrateWithdrawable(beneficiary);

        assertEq(donations.withdrawable(donorA), 0, "old address zero");
        assertEq(donations.withdrawable(beneficiary), claimAmount, "new address credited");

        uint256 balanceBefore = beneficiary.balance;
        vm.prank(beneficiary);
        donations.withdraw();
        assertEq(beneficiary.balance, balanceBefore + claimAmount, "beneficiary withdrew migrated funds");
    }
}
