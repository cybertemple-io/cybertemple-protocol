// SPDX-License-Identifier: MIT
pragma solidity ^0.8.34;

import "../utils/MonkTestBase.sol";

contract MonkDonationsGasTest is MonkTestBase {
    function testGas_DonateSingleUnderBudget() public {
        uint256 gasBefore = gasleft();
        _donate(donorA, 1, 1);
        uint256 gasUsed = gasBefore - gasleft();

        assertLt(gasUsed, 250_000, "single donate gas budget");
    }

    function testGas_DonateBatchHundredUnderBudget() public {
        CyberTempleDonations.DonationEntry[]
            memory entries = new CyberTempleDonations.DonationEntry[](100);
        for (uint256 i = 0; i < 100; ++i) {
            entries[i] = CyberTempleDonations.DonationEntry({
                monkId: (i % donations.MAX_MONK_ID()) + 1,
                units: 1
            });
        }

        uint256 gasBefore = gasleft();
        vm.prank(donorA);
        donations.donateBatch{value: 100 * donations.donationUnit()}(entries);
        uint256 gasUsed = gasBefore - gasleft();

        assertLt(gasUsed, 6_500_000, "batch donate gas budget");
    }

    function testGas_WithdrawUnderBudget() public {
        (uint256 roundId, ) = _prepareRoundWithOwnerSync(1, 1, 0);
        vm.prank(donorA);
        donations.supporterClaim(roundId);

        uint256 gasBefore = gasleft();
        vm.prank(donorA);
        donations.withdraw();
        uint256 gasUsed = gasBefore - gasleft();

        assertLt(gasUsed, 120_000, "withdraw gas budget");
    }
}
