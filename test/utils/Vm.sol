// SPDX-License-Identifier: MIT
pragma solidity ^0.8.34;

interface Vm {
    struct Log {
        bytes32[] topics;
        bytes data;
        address emitter;
    }

    function warp(uint256) external;
    function roll(uint256) external;
    function deal(address who, uint256 newBalance) external;
    function prank(address msgSender) external;
    function prank(address msgSender, address txOrigin) external;
    function startPrank(address msgSender) external;
    function stopPrank() external;
    function expectRevert(bytes calldata) external;
    function expectEmit(bool, bool, bool, bool) external;
    function expectEmit(bool, bool, bool, bool, address) external;
    function recordLogs() external;
    function getRecordedLogs() external returns (Log[] memory);
    function targetContract(address) external;
    function targetSender(address) external;
    function assume(bool) external;
    function createSelectFork(string calldata) external returns (uint256);
    function createSelectFork(
        string calldata,
        uint256
    ) external returns (uint256);
    function envOr(
        string calldata,
        string calldata
    ) external returns (string memory);
    function envOr(
        string calldata,
        address
    ) external returns (address);
    function envOr(
        string calldata,
        uint256
    ) external returns (uint256);
    function snapshotState() external returns (uint256);
    function revertToState(uint256) external returns (bool);
    function pauseGasMetering() external;
    function resumeGasMetering() external;
}
