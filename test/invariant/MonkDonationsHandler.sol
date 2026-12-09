// SPDX-License-Identifier: MIT
pragma solidity ^0.8.34;

import "../utils/TestBase.sol";
import "../../CyberTempleDonations.sol";

contract MonkDonationsHandler is TestBase {
    CyberTempleDonations public immutable donations;

    address[] internal actors;
    mapping(uint256 => bool) internal seenMonk;

    uint256 public expectedPot;
    uint256 public expectedUnits;
    uint256 public expectedCarryOver;
    uint256 public expectedSelectedCount;

    constructor(CyberTempleDonations _donations) {
        donations = _donations;
        actors.push(address(0xAA01));
        actors.push(address(0xAA02));
        actors.push(address(0xAA03));
        actors.push(address(0xAA04));
    }

    function donate(
        uint256 actorSeed,
        uint256 monkSeed,
        uint256 unitsSeed
    ) external {
        uint256 monkId = bound(monkSeed, 1, 200);
        uint256 units = bound(unitsSeed, 1, 5);
        address actor = actors[actorSeed % actors.length];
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

    function topUpCarryOver(uint256 actorSeed, uint256 amountSeed) external {
        uint256 amount = bound(amountSeed, 1, 1 ether);
        address actor = actors[actorSeed % actors.length];

        vm.deal(actor, actor.balance + amount);
        vm.prank(actor);
        donations.topUpCarryOver{value: amount}();

        expectedCarryOver += amount;
    }
}
