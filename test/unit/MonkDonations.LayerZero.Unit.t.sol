// SPDX-License-Identifier: MIT
pragma solidity ^0.8.34;

import "../utils/MonkTestBase.sol";

contract MonkDonationsLayerZeroUnitTest is MonkTestBase {
    function test_AllowInitializePathAcceptsTrustedPeer() public view {
        Origin memory origin = Origin({srcEid: SRC_CHAIN_ID, sender: _remotePeer(), nonce: 1});

        assertTrue(donations.allowInitializePath(origin), "trusted path");
    }

    function test_AllowInitializePathRejectsWrongPeer() public view {
        Origin memory origin =
            Origin({srcEid: SRC_CHAIN_ID, sender: bytes32(uint256(uint160(address(0x9999)))), nonce: 1});

        assertFalse(donations.allowInitializePath(origin), "wrong peer");
    }

    function test_LzReceiveMirrorsTokenOwner() public {
        _deliverTokenOwnerMirror(1, nftOwner, 1);

        assertEq(donations.tokenOwnerMirror(1), nftOwner, "mirrored owner");
        assertEq(donations.tokenOwnerMirrorNonce(1), 1, "mirrored nonce");
    }

    function test_LzReceiveIgnoresAddressZero() public {
        _deliverTokenOwnerMirror(1, nftOwner, 1);
        _deliverTokenOwnerMirror(1, address(0), 2); // Should be ignored

        // The mirror should retain the original valid owner instead of address(0)
        assertEq(donations.tokenOwnerMirror(1), nftOwner, "mirrored owner retained");
        assertEq(donations.tokenOwnerMirrorNonce(1), 1, "nonce not updated for address(0)");
    }

    function test_FinalizeRoundWithSyncedOwner() public {
        uint256 requestId = _fillAllMonks(1, 1, 0);
        _fulfillWinner(requestId, 1);

        assertEq(
            uint256(_roundState(1)),
            uint256(CyberTempleDonations.RoundState.SUPPORT_CLAIM_PERIOD),
            "support claims open while awaiting owner"
        );
        assertFalse(_roundNftOwnerSynced(1), "owner still pending");

        _deliverTokenOwnerMirror(1, nftOwner, 1);

        vm.prank(nftOwner);
        donations.finalizeRoundWithSyncedOwner(1);

        assertEq(
            uint256(_roundState(1)),
            uint256(CyberTempleDonations.RoundState.SUPPORT_CLAIM_PERIOD),
            "finalized into claim period"
        );
        assertEq(_roundNftOwnerAddress(1), nftOwner, "credited to mirrored owner");
    }

    function test_FinalizeRoundWithSyncedOwnerRevertsWhenMirrorEmpty() public {
        uint256 requestId = _fillAllMonks(1, 1, 0);
        _fulfillWinner(requestId, 1);

        vm.expectRevert(abi.encodeWithSelector(CyberTempleDonations.OwnerNotSynced.selector));
        donations.finalizeRoundWithSyncedOwner(1);
    }

    function test_FulfillWinnerUsesMirroredOwnerWithoutAwaitingSync() public {
        (uint256 roundId,) = _prepareRoundWithMirroredOwner(1, 1, 0);

        assertFalse(_roundNftOwnerSynced(roundId), "owner still pending");
        assertEq(
            uint256(_roundState(roundId)),
            uint256(CyberTempleDonations.RoundState.SUPPORT_CLAIM_PERIOD),
            "claim period opened immediately"
        );

        vm.prank(nftOwner);
        donations.finalizeRoundWithSyncedOwner(roundId);

        assertTrue(_roundNftOwnerSynced(roundId), "owner synced after manual sync");
        assertEq(_roundNftOwnerAddress(roundId), nftOwner, "mirrored owner used");
    }

    function test_LzReceiveRevertsWhenPaused() public {
        uint256 requestId = _fillAllMonks(1, 1, 0);
        _fulfillWinner(requestId, 1);

        vm.prank(signer1);
        donations.emergencyPause();

        vm.expectRevert(abi.encodeWithSelector(CyberTempleDonations.ContractPaused.selector));
        _deliverOwnerSync(1, 1, nftOwner, 1);
    }

    function test_LzReceiveRejectsWrongRemoteWithoutStateChange() public {
        uint256 requestId = _fillAllMonks(1, 1, 0);
        _fulfillWinner(requestId, 1);

        bytes memory payload = abi.encode(uint256(1), uint256(1), nftOwner, uint256(1));
        // Deliver from a wrong sender (0x9999 instead of l1Sender)
        lzEndpoint.deliver(address(donations), SRC_CHAIN_ID, bytes32(uint256(uint160(address(0x9999)))), 1, payload);

        assertFalse(_roundNftOwnerSynced(1), "owner not synced");
        assertEq(
            uint256(_roundState(1)), uint256(CyberTempleDonations.RoundState.SUPPORT_CLAIM_PERIOD), "state unchanged"
        );
    }

    function test_LzReceiveConsumesOrderedNonceOnTerminalInvalidRound() public {
        _executeMultisig(abi.encodeWithSelector(donations.setRequireOrderedMessages.selector, true, uint256(0)));

        bytes memory payload = abi.encode(uint256(999), uint256(1), nftOwner, uint256(1));

        lzEndpoint.deliver(address(donations), SRC_CHAIN_ID, _remotePeer(), 1, payload);

        bytes32 srcKey = keccak256(abi.encode(SRC_CHAIN_ID, _remotePeer()));
        assertEq(donations.lastNonceBySrc(srcKey), 1, "ordered nonce should advance on terminal reject");
    }

    function test_SetRequireOrderedMessagesBootstrapNonceAllowsLateEnable() public {
        _deliverTokenOwnerMirror(1, nftOwner, 1);

        _executeMultisig(abi.encodeWithSelector(donations.setRequireOrderedMessages.selector, true, uint256(1)));

        _deliverTokenOwnerMirror(1, beneficiary, 2);

        bytes32 srcKey = keccak256(abi.encode(SRC_CHAIN_ID, _remotePeer()));
        assertEq(donations.lastNonceBySrc(srcKey), 2, "ordered cursor seeded then advanced");
        assertEq(donations.tokenOwnerMirror(1), beneficiary, "next message accepted after bootstrap");
        assertEq(donations.tokenOwnerMirrorNonce(1), 2, "mirror nonce advanced after bootstrap");
    }

    function test_SkipMessageCallsEndpoint() public {
        _executeMultisig(abi.encodeWithSelector(donations.skipMessage.selector, uint64(1), uint256(0)));

        assertTrue(lzEndpoint.skipCalled(), "skip called");
        assertEq(lzEndpoint.lastSkipSrcEid(), SRC_CHAIN_ID, "skip src eid");
        assertEq(lzEndpoint.lastSkipSender(), _remotePeer(), "skip sender");
        assertEq(lzEndpoint.lastSkipNonce(), 1, "skip nonce");
    }

    function test_SkipMessageConsumesOrderedNonceAndUnblocksNextMessage() public {
        _executeMultisig(abi.encodeWithSelector(donations.setRequireOrderedMessages.selector, true, uint256(0)));

        _executeMultisig(abi.encodeWithSelector(donations.skipMessage.selector, uint64(1), uint256(1)));

        bytes32 srcKey = keccak256(abi.encode(SRC_CHAIN_ID, _remotePeer()));
        assertEq(donations.lastNonceBySrc(srcKey), 1, "skip should consume ordered nonce");

        _deliverTokenOwnerMirror(1, nftOwner, 2);

        assertEq(donations.lastNonceBySrc(srcKey), 2, "next ordered message should advance cursor");
        assertEq(donations.tokenOwnerMirror(1), nftOwner, "mirror updated");
        assertEq(donations.tokenOwnerMirrorNonce(1), 2, "mirror nonce updated");
    }
}
