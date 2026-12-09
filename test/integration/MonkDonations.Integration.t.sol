// SPDX-License-Identifier: MIT
pragma solidity ^0.8.34;

import "../utils/MonkTestBase.sol";

contract MonkDonationsIntegrationTest is MonkTestBase {
    function test_Integration_FullHappyPath() public {
        (uint256 roundId, ) = _prepareRoundWithMirroredOwner(1, 2, 5);

        assertEq(donations.currentRound(), 2, "next round auto-started");
        assertEq(
            uint256(_roundState(roundId)),
            uint256(CyberTempleDonations.RoundState.SUPPORT_CLAIM_PERIOD),
            "claim period open"
        );

        uint256 donorABalanceBefore = donorA.balance;
        uint256 donorBBalanceBefore = donorB.balance;
        uint256 ownerBalanceBefore = nftOwner.balance;
        uint256 devBalanceBefore = dev.balance;

        vm.prank(donorA);
        donations.supporterClaim(roundId);
        vm.prank(donorB);
        donations.supporterClaim(roundId);

        assertGt(
            _roundReservedSupportPool(roundId),
            0,
            "residual should remain before sweep"
        );

        vm.prank(nftOwner);
        donations.finalizeRoundWithSyncedOwner(roundId);

        vm.warp(_roundSupportClaimDeadline(roundId) + 1);
        vm.prank(donorC);
        donations.sweepUnclaimedSupport(roundId);

        vm.prank(donorA);
        donations.withdraw();
        vm.prank(donorB);
        donations.withdraw();
        vm.prank(nftOwner);
        donations.withdraw();
        vm.prank(dev);
        donations.withdraw();

        assertGt(donorA.balance, donorABalanceBefore, "donorA received ETH");
        assertGt(donorB.balance, donorBBalanceBefore, "donorB received ETH");
        assertGt(ownerBalanceBefore + 1, ownerBalanceBefore, "sanity");
        assertGt(nftOwner.balance, ownerBalanceBefore, "owner received ETH");
        assertGt(dev.balance, devBalanceBefore, "dev received ETH");
        assertEq(
            uint256(_roundState(roundId)),
            uint256(CyberTempleDonations.RoundState.FINALIZED),
            "round finalized"
        );
    }

    function test_Integration_AbortAndRefundFlow() public {
        _fillAllMonks(1, 1, 0);
        vm.warp(block.timestamp + donations.SIGNER_ABORT_TIMEOUT() + 1);

        vm.prank(signer1);
        donations.signerAbortStuckRound(1);

        uint256[] memory donorCMonks = new uint256[](3);
        donorCMonks[0] = 2;
        donorCMonks[1] = 3;
        donorCMonks[2] = 4;

        vm.prank(donorA);
        donations.supportRefund(1, 1);
        vm.prank(donorC);
        donations.supportRefundBatch(1, donorCMonks);

        uint256 donorABalanceBefore = donorA.balance;
        uint256 donorCBalanceBefore = donorC.balance;

        vm.prank(donorA);
        donations.withdraw();
        vm.prank(donorC);
        donations.withdraw();

        assertGt(donorA.balance, donorABalanceBefore, "donorA refund withdrawn");
        assertGt(donorC.balance, donorCBalanceBefore, "donorC refund withdrawn");
        assertEq(
            uint256(_roundState(1)),
            uint256(CyberTempleDonations.RoundState.ABORTED),
            "historical round aborted"
        );
        assertEq(donations.currentRound(), 2, "donations resumed at next round");
    }

    function test_Integration_OwnerFallbackThenClaimAndSweep() public {
        uint256 requestId = _fillAllMonks(1, 2, 5);
        _fulfillWinner(requestId, 1);

        vm.prank(donorA);
        donations.supporterClaim(1);

        assertGt(
            _roundReservedSupportPool(1),
            0,
            "residual or unclaimed donor pool should remain"
        );

        vm.warp(_roundNftOwnerClaimDeadline(1) + 1);
        vm.prank(beneficiary);
        donations.nftOwnerFallback(1, beneficiary);

        vm.warp(_roundSupportClaimDeadline(1) + 1);
        vm.prank(donorB);
        donations.sweepUnclaimedSupport(1);

        assertEq(
            _roundNftOwnerAddress(1),
            beneficiary,
            "fallback recipient stored"
        );
        assertEq(
            uint256(_roundState(1)),
            uint256(CyberTempleDonations.RoundState.FINALIZED),
            "round finalized after sweep"
        );
        assertGt(donations.withdrawable(beneficiary), 0, "beneficiary credited");
    }

    function test_Integration_OrderedBootstrapSkipThenOwnerSyncFinalize() public {
        // Seed one historical mirror update before ordered mode is enabled.
        _deliverTokenOwnerMirror(2, nftOwner, 1);

        _executeMultisig(
            abi.encodeWithSelector(
                donations.setRequireOrderedMessages.selector,
                true,
                uint256(1)
            )
        );

        uint256 requestId = _fillAllMonks(1, 2, 5);
        _fulfillWinner(requestId, 1);

        assertEq(donations.currentRound(), 2, "next round auto-started");
        assertEq(
            uint256(_roundState(1)),
            uint256(CyberTempleDonations.RoundState.SUPPORT_CLAIM_PERIOD),
            "support claim should open while owner sync is pending"
        );
        assertFalse(_roundNftOwnerSynced(1), "owner sync still pending");

        _executeMultisig(
            abi.encodeWithSelector(
                donations.skipMessage.selector,
                uint64(2),
                uint256(2)
            )
        );

        bytes32 srcKey = keccak256(abi.encode(SRC_CHAIN_ID, _remotePeer()));
        assertEq(
            donations.lastNonceBySrc(srcKey),
            2,
            "skip should consume the missing ordered nonce"
        );

        _deliverOwnerSync(1, 1, beneficiary, 3);

        assertEq(
            donations.lastNonceBySrc(srcKey),
            3,
            "owner sync should advance ordered nonce"
        );
        assertEq(
            donations.tokenOwnerMirror(1),
            beneficiary,
            "winning monk mirror updated"
        );
        assertEq(
            _roundNftOwnerAddress(1),
            beneficiary,
            "awaiting round finalized to synced owner"
        );
        assertEq(
            uint256(_roundState(1)),
            uint256(CyberTempleDonations.RoundState.SUPPORT_CLAIM_PERIOD),
            "round resumes normal donor-claim flow"
        );
        assertGt(
            donations.withdrawable(beneficiary),
            0,
            "beneficiary credited with owner pool"
        );
    }
}
