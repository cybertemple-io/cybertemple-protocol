// SPDX-License-Identifier: MIT
pragma solidity ^0.8.34;

import "../utils/MonkTestBase.sol";

contract MonkDonationsFuzzTest is MonkTestBase {
    function testFuzz_DonateAccumulatesUnits(
        uint256 monkSeed,
        uint256 unitsSeedA,
        uint256 unitsSeedB
    ) public {
        uint256 monkId = bound(monkSeed, 1, donations.MAX_MONK_ID());
        uint256 unitsA = bound(unitsSeedA, 1, 20);
        uint256 unitsB = bound(unitsSeedB, 1, 20);

        _donate(donorA, monkId, unitsA);
        _donate(donorA, monkId, unitsB);

        assertEq(
            _donorUnits(1, monkId, donorA),
            unitsA + unitsB,
            "donor units"
        );
        assertEq(
            _monkUnits(1, monkId),
            unitsA + unitsB,
            "monk units"
        );
        assertEq(
            _roundTotalUnits(1),
            unitsA + unitsB,
            "round total units"
        );
    }

    function testFuzz_SetClaimWindowsBeforeDonations(
        uint256 donorWindowSeed,
        uint256 ownerWindowSeed
    ) public {
        uint256 donorWindow = bound(
            donorWindowSeed,
            1,
            donations.MAX_CLAIM_WINDOW()
        );
        uint256 ownerWindow = bound(
            ownerWindowSeed,
            1,
            donations.MAX_CLAIM_WINDOW()
        );

        _executeMultisig(
            abi.encodeWithSelector(
                donations.setClaimWindows.selector,
                donorWindow,
                ownerWindow
            )
        );

        assertEq(
            donations.supporterClaimWindow(),
            donorWindow,
            "donor window updated"
        );
        assertEq(
            donations.ownerClaimWindow(),
            ownerWindow,
            "owner window updated"
        );
    }

    function testFuzz_TopUpCarryOverAccumulates(
        uint256 amountSeedA,
        uint256 amountSeedB
    ) public {
        uint256 amountA = bound(amountSeedA, 1, 10 ether);
        uint256 amountB = bound(amountSeedB, 1, 10 ether);

        vm.prank(donorA);
        donations.topUpCarryOver{value: amountA}();
        vm.prank(donorB);
        donations.topUpCarryOver{value: amountB}();

        assertEq(
            donations.carryOverPool(),
            amountA + amountB,
            "carry over accumulation"
        );
    }

    function testFuzz_SetPayoutPercentagesBeforeDonations(
        uint256 winnerSeed,
        uint256 ownerSeed
    ) public {
        uint256 supportBp = bound(winnerSeed, 1, 9_998);
        uint256 ownerBp = bound(ownerSeed, 0, 9_998 - supportBp);

        _executeMultisig(
            abi.encodeWithSelector(
                donations.setPayoutPercentages.selector,
                supportBp,
                ownerBp
            )
        );

        assertEq(donations.supportBp(), supportBp, "winner bp");
        assertEq(donations.nftOwnerBp(), ownerBp, "owner bp");
    }
}
