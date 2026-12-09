// SPDX-License-Identifier: MIT
pragma solidity ^0.8.34;

import "../../CyberTempleDonations.sol";
import "../utils/TestBase.sol";

contract MonkDonationsForkTest is TestBase {
    function testFork_LiveDeploymentBasicViewChecks() public {
        string memory rpcUrl = vm.envOr("MONK_FORK_RPC_URL", string(""));
        address live = vm.envOr("MONK_LIVE_ADDRESS", address(0));

        if (bytes(rpcUrl).length == 0 || live == address(0)) {
            return;
        }

        vm.createSelectFork(rpcUrl);
        CyberTempleDonations liveMonk = CyberTempleDonations(
            payable(live)
        );

        assertGt(liveMonk.currentRound(), 0, "live current round");
        assertGt(uint256(liveMonk.trustedSrcEid()), 0, "trusted src eid");
        assertGt(liveMonk.donationUnit(), 0, "donation unit");
    }

    function testFork_LiveRoundGetterDoesNotRevert() public {
        string memory rpcUrl = vm.envOr("MONK_FORK_RPC_URL", string(""));
        address live = vm.envOr("MONK_LIVE_ADDRESS", address(0));
        uint256 roundId = vm.envOr("MONK_FORK_ROUND_ID", uint256(1));

        if (bytes(rpcUrl).length == 0 || live == address(0)) {
            return;
        }

        vm.createSelectFork(rpcUrl);
        CyberTempleDonations liveMonk = CyberTempleDonations(
            payable(live)
        );

        if (roundId > liveMonk.currentRound()) {
            return;
        }

        uint256 stateValue = uint256(liveMonk.getRound(roundId).state);
        assertLe(stateValue, 6, "enum range");
    }
}
