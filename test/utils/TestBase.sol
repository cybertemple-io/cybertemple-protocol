// SPDX-License-Identifier: MIT
pragma solidity ^0.8.34;

import "./Vm.sol";

abstract contract TestBase {
    Vm internal constant vm =
        Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    error AssertionFailed(string reason);

    function assertTrue(bool value, string memory reason) internal pure {
        if (!value) revert AssertionFailed(reason);
    }

    function assertFalse(bool value, string memory reason) internal pure {
        if (value) revert AssertionFailed(reason);
    }

    function assertEq(uint256 a, uint256 b, string memory reason) internal pure {
        if (a != b) revert AssertionFailed(reason);
    }

    function assertEq(int256 a, int256 b, string memory reason) internal pure {
        if (a != b) revert AssertionFailed(reason);
    }

    function assertEq(address a, address b, string memory reason) internal pure {
        if (a != b) revert AssertionFailed(reason);
    }

    function assertEq(bool a, bool b, string memory reason) internal pure {
        if (a != b) revert AssertionFailed(reason);
    }

    function assertEq(bytes32 a, bytes32 b, string memory reason) internal pure {
        if (a != b) revert AssertionFailed(reason);
    }

    function assertEq(bytes memory a, bytes memory b, string memory reason) internal pure {
        if (keccak256(a) != keccak256(b)) revert AssertionFailed(reason);
    }

    function assertEq(string memory a, string memory b, string memory reason) internal pure {
        if (keccak256(bytes(a)) != keccak256(bytes(b))) {
            revert AssertionFailed(reason);
        }
    }

    function assertGt(uint256 a, uint256 b, string memory reason) internal pure {
        if (a <= b) revert AssertionFailed(reason);
    }

    function assertGe(uint256 a, uint256 b, string memory reason) internal pure {
        if (a < b) revert AssertionFailed(reason);
    }

    function assertLt(uint256 a, uint256 b, string memory reason) internal pure {
        if (a >= b) revert AssertionFailed(reason);
    }

    function assertLe(uint256 a, uint256 b, string memory reason) internal pure {
        if (a > b) revert AssertionFailed(reason);
    }

    function bound(
        uint256 x,
        uint256 min,
        uint256 max
    ) internal pure returns (uint256 result) {
        if (min > max) revert AssertionFailed("bound: min > max");
        if (min == max) return min;

        uint256 size = max - min + 1;
        result = min + (x % size);
    }
}
