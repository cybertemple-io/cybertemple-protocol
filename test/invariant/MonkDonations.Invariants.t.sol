// SPDX-License-Identifier: MIT
pragma solidity ^0.8.34;

import "../utils/MonkTestBase.sol";

contract MonkDonationsInvariantTest is MonkTestBase {
    mapping(uint256 => bool) internal seenMonk;

    uint256 public expectedPot;
    uint256 public expectedUnits;
    uint256 public expectedCarryOver;
    uint256 public expectedSelectedCount;

    function handlerDonate(
        uint256 actorSeed,
        uint256 monkSeed,
        uint256 unitsSeed
    ) public {
        uint256 monkId = bound(monkSeed, 1, 200);
        uint256 units = bound(unitsSeed, 1, 5);
        address actor = _actor(actorSeed);
        uint256 amount = units * donations.donationUnit();

        vm.deal(actor, actor.balance + amount);
        vm.prank(actor);
        donations.donate{value: amount}(monkId);

        expectedPot += amount;
        expectedUnits += units;
        if (!seenMonk[monkId]) {
            seenMonk[monkId] = true;
            expectedSelectedCount++;
        }
    }

    function handlerTopUpCarryOver(uint256 actorSeed, uint256 amountSeed) public {
        uint256 amount = bound(amountSeed, 1, 1 ether);
        address actor = _actor(actorSeed);

        vm.deal(actor, actor.balance + amount);
        vm.prank(actor);
        donations.topUpCarryOver{value: amount}();

        expectedCarryOver += amount;
    }

    function invariant_CurrentRoundStaysOpenBeforeVRFThreshold() public {
        assertEq(donations.currentRound(), 1, "current round");
        assertEq(
            uint256(_roundState(1)),
            uint256(CyberTempleDonations.RoundState.DONATING),
            "state should stay donating"
        );
    }

    function invariant_RoundAccountingMatchesModel() public {
        assertEq(
            _roundTotalDonations(1),
            expectedPot,
            "pot mismatch"
        );
        assertEq(
            _roundTotalUnits(1),
            expectedUnits,
            "units mismatch"
        );
        assertEq(
            _roundSelectedCount(1),
            expectedSelectedCount,
            "selected count mismatch"
        );
        assertEq(
            donations.carryOverPool(),
            expectedCarryOver,
            "carry over mismatch"
        );
    }

    function invariant_BalanceEqualsPotPlusCarryOver() public {
        assertEq(
            address(donations).balance,
            _roundTotalDonations(1) + donations.carryOverPool(),
            "balance accounting"
        );
    }

    function _actor(uint256 seed) internal pure returns (address) {
        uint256 pick = seed % 4;
        if (pick == 0) return address(0xAA01);
        if (pick == 1) return address(0xAA02);
        if (pick == 2) return address(0xAA03);
        return address(0xAA04);
    }
}
