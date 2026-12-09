// SPDX-License-Identifier: MIT
pragma solidity ^0.8.34;

import "../utils/MonkTestBase.sol";

contract MonkDonationsMultisigUnitTest is MonkTestBase {
    function test_ConstructorInitializesRoundAndMultisig() public {
        assertEq(donations.currentRound(), 1, "current round");
        assertEq(
            uint256(_roundState(1)),
            uint256(CyberTempleDonations.RoundState.DONATING),
            "round state"
        );
        assertEq(donations.multisigAddress(), address(this), "multisig address");
        assertTrue(donations.isSigner(signer1), "signer1 active");
        assertTrue(donations.isSigner(signer2), "signer2 active");
        assertTrue(donations.isSigner(signer3), "signer3 active");
    }

    function test_ConstructorRejectsZeroMultisigAddress() public {
        address[] memory signers = new address[](2);
        signers[0] = signer1;
        signers[1] = signer2;

        vm.expectRevert(
            abi.encodeWithSelector(CyberTempleDonations.ZeroAddress.selector)
        );
        new CyberTempleDonations(
            address(vrf),
            KEY_HASH,
            SUB_ID,
            address(lzEndpoint),
            SRC_CHAIN_ID,
            bytes32(uint256(uint160(l1Sender))),
            dev,
            signers,
            address(0)
        );
    }

    function test_OnlyMultisigCanCallConfigSetters() public {
        // Non-multisig call should revert
        vm.prank(signer1);
        vm.expectRevert(
            abi.encodeWithSelector(CyberTempleDonations.NotMultisig.selector)
        );
        donations.setDonationUnit(0.02 ether);

        // Multisig call should succeed
        vm.prank(address(this));
        donations.setDonationUnit(0.02 ether);
        assertEq(donations.donationUnit(), 0.02 ether, "donation unit updated");
    }

    function test_EmergencyPauseBySignerAndUnpauseByMultisig() public {
        // Non-signer cannot pause
        vm.prank(donorA);
        vm.expectRevert(
            abi.encodeWithSelector(CyberTempleDonations.NotASigner.selector)
        );
        donations.emergencyPause();
        assertFalse(donations.paused(), "non-signer must not pause");

        // Any single signer can pause immediately
        vm.prank(signer1);
        donations.emergencyPause();
        assertTrue(donations.paused(), "signer1 should pause immediately");

        // Non-multisig cannot unpause
        vm.prank(signer2);
        vm.expectRevert(
            abi.encodeWithSelector(CyberTempleDonations.NotMultisig.selector)
        );
        donations.unpause();

        // Multisig can unpause
        vm.prank(address(this));
        donations.unpause();
        assertFalse(donations.paused(), "multisig unpauses");
    }

    function test_SetSignerByMultisigOnly() public {
        // Non-multisig cannot call setSigner
        vm.prank(signer1);
        vm.expectRevert(
            abi.encodeWithSelector(CyberTempleDonations.NotMultisig.selector)
        );
        donations.setSigner(donorA, true);

        // Multisig can add signer
        vm.prank(address(this));
        donations.setSigner(donorA, true);
        assertTrue(donations.isSigner(donorA), "donorA should be signer");

        // Added signer can now pause
        vm.prank(donorA);
        donations.emergencyPause();
        assertTrue(donations.paused(), "donorA pause should succeed");

        vm.prank(address(this));
        donations.unpause();

        // Multisig can remove signer
        vm.prank(address(this));
        donations.setSigner(donorA, false);
        assertFalse(donations.isSigner(donorA), "donorA should not be signer");

        // Removed signer can no longer pause
        vm.prank(donorA);
        vm.expectRevert(
            abi.encodeWithSelector(CyberTempleDonations.NotASigner.selector)
        );
        donations.emergencyPause();
    }
}
