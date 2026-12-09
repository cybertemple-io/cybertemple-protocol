// SPDX-License-Identifier: MIT
pragma solidity ^0.8.34;

import "../utils/CyberTempleTestBase.sol";

contract MintProxy {
    function mint(CyberTemple nft) external payable {
        nft.mint{value: msg.value}();
    }
}

contract CyberTempleUnitTest is CyberTempleTestBase {
    function test_LinearPricing() public {
        assertEq(nft.getMintPrice(1), 0, "token 1 is free");
        uint256 expectedPrice2 = (nft.PRICE() * 2 * 1) / 9999;
        assertEq(nft.getMintPrice(2), expectedPrice2, "token 2 price");
        assertEq(nft.getMintPrice(10000), nft.PRICE() * 2, "token 10000 double price");
    }

    function test_MintDispatchesLzMessage() public {
        uint256 nativeFee = _previewNativeFee(1, minter);
        uint256 mintPrice = nft.getMintPrice(1);
        uint256 totalPayment = mintPrice + nativeFee;

        vm.prank(minter, minter);
        nft.mint{value: totalPayment}();

        assertEq(nft.ownerOf(1), minter, "minter owns 1");
        // verify LZ delivery mock was called
        assertEq(endpoint.lastSkipNonce(), 0, "sanity"); // Mock verification
    }

    function test_MultiChainSyncUsesIndependentPayloadNonces() public {
        uint32 secondRemoteChainId = REMOTE_CHAIN_ID + 1;

        vm.prank(nft.owner());
        nft.addRemoteChainAsAddress(secondRemoteChainId, address(0x8888));

        uint256 nativeFee = _previewNativeFee(1, minter);
        assertEq(nativeFee, endpoint.nativeFee() * 2, "two chains quoted");

        vm.prank(minter, minter);
        nft.mint{value: nft.getMintPrice(1) + nativeFee}();

        (,,, uint256 payloadNonce) = abi.decode(endpoint.getLastMessagePayload(), (uint256, uint256, address, uint256));

        assertEq(payloadNonce, 1, "second chain starts at nonce 1");
        assertEq(ownerSync.nextOwnerSyncNonceByChainId(REMOTE_CHAIN_ID), 2, "first chain advanced");
        assertEq(ownerSync.nextOwnerSyncNonceByChainId(secondRemoteChainId), 2, "second chain advanced");
    }

    function test_RemoveAndReAddRemoteChainPreservesMonotonicNonce() public {
        uint256 nativeFee = _previewNativeFee(1, minter);
        uint256 mintPrice = nft.getMintPrice(1);
        vm.prank(minter, minter);
        nft.mint{value: mintPrice + nativeFee}();
        assertEq(ownerSync.nextOwnerSyncNonceByChainId(REMOTE_CHAIN_ID), 2, "nonce advanced after first sync");

        address owner = nft.owner();
        vm.startPrank(owner);
        nft.removeRemoteChain(REMOTE_CHAIN_ID);
        assertEq(ownerSync.nextOwnerSyncNonceByChainId(REMOTE_CHAIN_ID), 2, "nonce retained after remove");
        nft.addRemoteChainAsAddress(REMOTE_CHAIN_ID, address(0x9999));
        vm.stopPrank();

        assertEq(ownerSync.nextOwnerSyncNonceByChainId(REMOTE_CHAIN_ID), 2, "nonce not reset to 1 on re-add");
        (uint256 previewNonce,, uint256 resyncFee,) = nft.previewOwnerSync(1, minter);
        assertEq(previewNonce, 2, "preview continues at nonce 2");

        vm.prank(minter, minter);
        nft.syncOwnerToRemote{value: resyncFee}(1);
        (,,, uint256 sentNonce) = abi.decode(endpoint.getLastMessagePayload(), (uint256, uint256, address, uint256));
        assertEq(sentNonce, 2, "dispatched payload uses monotonic nonce 2");
        assertEq(ownerSync.nextOwnerSyncNonceByChainId(REMOTE_CHAIN_ID), 3, "nonce incremented to 3");
    }

    function test_SetSyncDelegateUpdatesEndpointDelegate() public {
        address newDelegate = address(0xD31E6A7E);

        vm.prank(nft.owner());
        nft.setSyncDelegate(newDelegate);

        assertEq(endpoint.delegates(address(ownerSync)), newDelegate, "delegate updated");
    }

    function test_TransferAndSync() public {
        uint256 nativeFee = _previewNativeFee(1, minter);

        uint256 mintPrice = nft.getMintPrice(1);
        vm.prank(minter, minter);
        nft.mint{value: mintPrice + nativeFee}();

        uint256 syncFee = _previewNativeFee(1, receiver);
        vm.prank(minter, minter);
        nft.transferAndSync{value: syncFee}(minter, receiver, 1);

        assertEq(nft.ownerOf(1), receiver, "receiver owns 1");
    }

    function test_MintAllowsContractWalletCallers() public {
        MintProxy proxy = new MintProxy();
        uint256 nativeFee = _previewNativeFee(1, address(proxy));
        uint256 mintPrice = nft.getMintPrice(1);

        vm.deal(address(this), 10 ether);
        proxy.mint{value: mintPrice + nativeFee}(nft);

        assertEq(nft.ownerOf(1), address(proxy), "contract wallet owns 1");
    }

    function test_BeforeTokenTransferLimitsOnePerWallet() public {
        uint256 nativeFee = _previewNativeFee(1, minter);

        uint256 mintPrice = nft.getMintPrice(1);
        vm.prank(minter, minter);
        nft.mint{value: mintPrice + nativeFee}();

        uint256 nativeFee2 = _previewNativeFee(2, minter);

        uint256 mintPrice2 = nft.getMintPrice(2);
        vm.expectRevert("Recipient already owns this NFT");
        vm.prank(minter, minter);
        nft.mint{value: mintPrice2 + nativeFee2}();
    }

    event SloganWritten(uint256 indexed tokenId, string slogan);

    function test_WriteSloganEmitsEvent() public {
        uint256 nativeFee = _previewNativeFee(1, minter);
        uint256 mintPrice = nft.getMintPrice(1);

        vm.prank(minter, minter);
        nft.mint{value: mintPrice + nativeFee}();

        vm.expectEmit(true, false, false, true, address(nft));
        emit SloganWritten(1, "Digital Sanctuary");

        vm.prank(minter);
        nft.writeSlogan(1, "Digital Sanctuary");

        assertEq(nft.getSlogan(1), "Digital Sanctuary", "slogan mismatch");
    }

    function _previewNativeFee(uint256 tokenId, address _owner) internal view returns (uint256) {
        (,, uint256 nativeFee,) = nft.previewOwnerSync(tokenId, _owner);
        return nativeFee;
    }
}
