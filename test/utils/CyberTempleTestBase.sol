// SPDX-License-Identifier: MIT
pragma solidity ^0.8.34;

import "../../cybertemple.sol";
import {OwnerMirrorSyncModule} from "../../contracts/OwnerMirrorSyncModule.sol";
import {ERC1967Proxy} from "@openzeppelin5/proxy/ERC1967/ERC1967Proxy.sol";
import "./TestBase.sol";
import "../mocks/MockLayerZeroEndpointV1Full.sol";

abstract contract CyberTempleTestBase is TestBase {
    CyberTemple internal nft;
    OwnerMirrorSyncModule internal ownerSync;
    MockLayerZeroEndpointV2Full internal endpoint;

    address internal owner = address(0xABCD);
    address internal minter = address(0xDA01);
    address internal receiver = address(0xDA02);
    address internal fallbackReceiver = address(0xDA03);

    uint32 internal constant REMOTE_CHAIN_ID = 101;

    function setUp() public virtual {
        endpoint = new MockLayerZeroEndpointV2Full();

        nft = new CyberTemple("https://api.monk.test/");
        OwnerMirrorSyncModule implementation = new OwnerMirrorSyncModule();
        ERC1967Proxy proxy = new ERC1967Proxy(
            address(implementation), abi.encodeCall(OwnerMirrorSyncModule.initialize, (nft.owner(), address(nft)))
        );
        ownerSync = OwnerMirrorSyncModule(payable(address(proxy)));

        vm.prank(nft.owner());
        nft.setOwnerSyncModule(address(ownerSync));

        vm.prank(nft.owner());
        nft.setSyncEndpoint(address(endpoint));
        nft.addRemoteChainAsAddress(REMOTE_CHAIN_ID, address(0x9999));

        vm.prank(nft.owner());
        nft.flipSaleState();

        vm.deal(minter, 10 ether);
        vm.deal(receiver, 10 ether);
    }
}
