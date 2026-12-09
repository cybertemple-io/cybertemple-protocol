// SPDX-License-Identifier: MIT
pragma solidity ^0.8.34;

import "../utils/MonkTestBase.sol";
import "../../cybertemple.sol";
import {OwnerMirrorSyncModule} from "../../contracts/OwnerMirrorSyncModule.sol";
import {ERC1967Proxy as ERC1967Proxy5} from "@openzeppelin5/proxy/ERC1967/ERC1967Proxy.sol";

contract CyberTempleDonationsIntegrationTest is MonkTestBase {
    CyberTemple internal nft;
    OwnerMirrorSyncModule internal ownerSync;

    function setUp() public override {
        super.setUp(); // Sets up vrf, mock endpoint, donations, signer mock multisig

        nft = new CyberTemple("https://api.monk.test/");
        OwnerMirrorSyncModule implementation = new OwnerMirrorSyncModule();
        ERC1967Proxy5 proxy = new ERC1967Proxy5(
            address(implementation), abi.encodeCall(OwnerMirrorSyncModule.initialize, (nft.owner(), address(nft)))
        );
        ownerSync = OwnerMirrorSyncModule(payable(address(proxy)));

        // Connect CyberTemple to Donations mapping via the owner-sync module.
        vm.prank(nft.owner());
        nft.setOwnerSyncModule(address(ownerSync));

        vm.prank(nft.owner());
        nft.setSyncEndpoint(address(lzEndpoint));
        nft.addRemoteChainAsAddress(SRC_CHAIN_ID, address(donations));

        vm.prank(nft.owner());
        nft.flipSaleState();

        _executeMultisig(abi.encodeWithSelector(donations.setTrustedRemoteAsAddress.selector, address(ownerSync)));
    }

    function test_Integration_MintTriggerMirrorAndSettle() public {
        uint256 tokenId = 1;

        // 1. User mints NFT on CyberTemple (L1)
        (,, uint256 nativeFee,) = nft.previewOwnerSync(tokenId, donorA);
        uint256 mintPrice = nft.getMintPrice(tokenId);

        vm.prank(donorA, donorA);
        nft.mint{value: mintPrice + nativeFee}();

        assertEq(nft.ownerOf(tokenId), donorA, "L1 ownership established");

        // 2. Deliver the emitted payload from the mock endpoint manually to Donations.
        // Since the bridge is mocked, we need to extract the payload and deliver it.
        // Thankfully we can just look up what `nextOwnerSyncNonce` was.
        uint64 nonce = 1;
        bytes memory payload = abi.encode(uint256(0), tokenId, donorA, nonce);

        lzEndpoint.deliver(
            address(donations), SRC_CHAIN_ID, bytes32(uint256(uint160(address(ownerSync)))), nonce, payload
        );

        // 3. Verify Cache on Donations
        assertEq(donations.tokenOwnerMirror(tokenId), donorA, "Mirror synced remotely");

        // 4. Fill round, triggering VRF, where winning monk == 1
        uint256 requestId = _fillAllMonks(1, 1, 0); // selectedMonk = 1

        // 5. VRF fulfilling lands on 1
        _fulfillWinner(requestId, 1);

        // 6. Requires manual sync now
        assertEq(
            uint256(_roundState(1)),
            uint256(CyberTempleDonations.RoundState.SUPPORT_CLAIM_PERIOD),
            "Into support claim period"
        );
        assertFalse(_roundNftOwnerSynced(1), "owner not synced yet");

        vm.prank(donorA);
        donations.finalizeRoundWithSyncedOwner(1);

        assertTrue(_roundNftOwnerSynced(1), "owner synced");
        assertEq(_roundNftOwnerAddress(1), donorA, "mapped owner for selected monk");
    }
}
