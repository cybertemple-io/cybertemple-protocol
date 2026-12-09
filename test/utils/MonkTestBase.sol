// SPDX-License-Identifier: MIT
pragma solidity ^0.8.34;

import "../../CyberTempleDonations.sol";
import "./TestBase.sol";
import "../mocks/MockLayerZeroEndpointV1Full.sol";
import "../mocks/MockVRFCoordinatorV2.sol";

abstract contract MonkTestBase is TestBase {
    CyberTempleDonations internal donations;
    MockVRFCoordinatorV2Plus internal vrf;
    MockLayerZeroEndpointV2Full internal lzEndpoint;

    address internal signer1 = address(0xA11CE);
    address internal signer2 = address(0xB0B);
    address internal signer3 = address(0xCAFE);

    address internal donorA = address(0xD0A0);
    address internal donorB = address(0xD0B0);
    address internal donorC = address(0xD0C0);
    address internal nftOwner = address(0x0A113);
    address internal beneficiary = address(0xBEEF);
    address internal dev = address(0xD3F);
    address internal l1Sender = address(0x1AA1);

    uint32 internal constant SRC_CHAIN_ID = 101;
    bytes32 internal constant KEY_HASH =
        0x6b65795f686173685f666f725f746573745f73756974655f76345f31355f3031;
    uint256 internal constant SUB_ID = 7;

    function setUp() public virtual {
        address[] memory signers = new address[](3);
        signers[0] = signer1;
        signers[1] = signer2;
        signers[2] = signer3;

        vrf = new MockVRFCoordinatorV2Plus();
        lzEndpoint = new MockLayerZeroEndpointV2Full();

        donations = new CyberTempleDonations(
            address(vrf),
            KEY_HASH,
            SUB_ID,
            address(lzEndpoint),
            SRC_CHAIN_ID,
            bytes32(uint256(uint160(l1Sender))),
            dev,
            signers,
            address(this)
        );

        _executeMultisig(
            abi.encodeWithSelector(
                donations.setTrustedRemoteAsAddress.selector,
                l1Sender
            )
        );

        _executeMultisig(
            abi.encodeWithSelector(
                donations.setDonationUnit.selector,
                0.01 ether
            )
        );

        vm.deal(donorA, 20_000 ether);
        vm.deal(donorB, 20_000 ether);
        vm.deal(donorC, 20_000 ether);
        vm.deal(nftOwner, 1 ether);
        vm.deal(beneficiary, 1 ether);
        vm.deal(dev, 1 ether);
        vm.roll(100);
        vm.warp(1_700_000_000);
    }

    function _executeMultisig(bytes memory data) internal returns (uint256 id) {
        vm.prank(donations.multisigAddress());
        (bool ok, bytes memory ret) = address(donations).call(data);
        if (!ok) {
            if (ret.length > 0) {
                assembly {
                    revert(add(ret, 32), mload(ret))
                }
            }
            revert("multisig call failed");
        }
        return 0;
    }

    function _queueMultisig(bytes memory /* data */) internal pure returns (uint256 id) {
        return 0;
    }

    /// @notice Returns the l1Sender address as a bytes32 peer.
    function _remotePeer() internal view returns (bytes32) {
        return bytes32(uint256(uint160(l1Sender)));
    }

    function _round(
        uint256 roundId
    ) internal view returns (CyberTempleDonations.RoundData memory) {
        return donations.getRound(roundId);
    }

    function _roundState(
        uint256 roundId
    ) internal view returns (CyberTempleDonations.RoundState) {
        return _round(roundId).state;
    }

    function _roundTotalDonations(
        uint256 roundId
    ) internal view returns (uint256) {
        return _round(roundId).totalDonations;
    }

    function _roundTotalUnits(uint256 roundId) internal view returns (uint256) {
        return _round(roundId).totalUnits;
    }

    function _roundSelectedCount(
        uint256 roundId
    ) internal view returns (uint256) {
        return _round(roundId).selectedCount;
    }

    function _roundSelectedMonk(
        uint256 roundId
    ) internal view returns (uint256) {
        return _round(roundId).selectedMonk;
    }

    function _roundSupporterPool(
        uint256 roundId
    ) internal view returns (uint256) {
        return _round(roundId).supporterPool;
    }

    function _roundReservedSupportPool(
        uint256 roundId
    ) internal view returns (uint256) {
        return _round(roundId).reservedSupportPool;
    }

    function _roundSupportClaimDeadline(
        uint256 roundId
    ) internal view returns (uint256) {
        return _round(roundId).supportClaimDeadline;
    }

    function _roundNftOwnerClaimDeadline(
        uint256 roundId
    ) internal view returns (uint256) {
        return _round(roundId).nftOwnerClaimDeadline;
    }

    function _roundNftOwnerSynced(
        uint256 roundId
    ) internal view returns (bool) {
        return _round(roundId).nftOwnerSynced;
    }

    function _roundNftOwnerAddress(
        uint256 roundId
    ) internal view returns (address) {
        return _round(roundId).nftOwnerAddress;
    }

    function _roundSupportClaimFinalized(
        uint256 roundId
    ) internal view returns (bool) {
        return _round(roundId).supportClaimFinalized;
    }

    function _donorUnits(
        uint256 roundId,
        uint256 monkId,
        address donor
    ) internal view returns (uint256) {
        return donations.donorUnits(roundId, monkId, donor);
    }

    function _monkUnits(
        uint256 roundId,
        uint256 monkId
    ) internal view returns (uint256) {
        return donations.monkUnits(roundId, monkId);
    }

    function _donate(
        address donor,
        uint256 monkId,
        uint256 units
    ) internal {
        uint256 amount = units * donations.donationUnit();
        vm.prank(donor);
        donations.donate{value: amount}(monkId);
    }

    function _donateBatchRange(
        address donor,
        uint256 startMonkId,
        uint256 endMonkId,
        uint256 skipMonkId
    ) internal {
        require(endMonkId >= startMonkId, "bad range");

        CyberTempleDonations.DonationEntry[]
            memory buffer = new CyberTempleDonations.DonationEntry[](100);
        uint256 count;
        uint256 unit = donations.donationUnit();

        for (uint256 monkId = startMonkId; monkId <= endMonkId; ++monkId) {
            if (monkId == skipMonkId) continue;

            buffer[count] = CyberTempleDonations.DonationEntry({
                monkId: monkId,
                units: 1
            });
            count++;

            if (count == 100 || monkId == endMonkId) {
                CyberTempleDonations.DonationEntry[]
                    memory batch = new CyberTempleDonations.DonationEntry[](
                        count
                    );
                for (uint256 i = 0; i < count; ++i) {
                    batch[i] = buffer[i];
                }

                vm.prank(donor);
                donations.donateBatch{value: count * unit}(batch);
                count = 0;
            }
        }

        if (count > 0) {
            CyberTempleDonations.DonationEntry[]
                memory batch = new CyberTempleDonations.DonationEntry[](
                    count
                );
            for (uint256 i = 0; i < count; ++i) {
                batch[i] = buffer[i];
            }

            vm.prank(donor);
            donations.donateBatch{value: count * unit}(batch);
        }
    }

    function _fillAllMonks(
        uint256 selectedMonk,
        uint256 donorAWinningUnits,
        uint256 donorBWinningUnits
    ) internal returns (uint256 requestId) {
        assertTrue(
            selectedMonk >= 1 && selectedMonk <= donations.MAX_MONK_ID(),
            "winning monk out of range"
        );

        if (donorAWinningUnits > 0) {
            _donate(donorA, selectedMonk, donorAWinningUnits);
        }
        if (donorBWinningUnits > 0) {
            _donate(donorB, selectedMonk, donorBWinningUnits);
        }

        _donateBatchRange(donorC, 1, donations.MAX_MONK_ID(), selectedMonk);

        requestId = vrf.lastRequestId();
        assertGt(requestId, 0, "vrf request was not created");
    }

    function _fulfillWinner(uint256 requestId, uint256 selectedMonk) internal {
        vrf.fulfillRequest(address(donations), requestId, selectedMonk - 1);
    }

    function _deliverOwnerSync(
        uint256 roundId,
        uint256 tokenId,
        address owner,
        uint256 sendNonce
    ) internal {
        bytes memory payload = abi.encode(roundId, tokenId, owner, sendNonce);
        lzEndpoint.deliver(
            address(donations),
            SRC_CHAIN_ID,
            _remotePeer(),
            uint64(sendNonce),
            payload
        );
    }

    function _deliverTokenOwnerMirror(
        uint256 tokenId,
        address owner,
        uint256 sendNonce
    ) internal {
        _deliverOwnerSync(0, tokenId, owner, sendNonce);
    }

    function _prepareRoundWithOwnerSync(
        uint256 selectedMonk,
        uint256 donorAWinningUnits,
        uint256 donorBWinningUnits
    ) internal returns (uint256 roundId, uint256 requestId) {
        roundId = 1;
        requestId = _fillAllMonks(
            selectedMonk,
            donorAWinningUnits,
            donorBWinningUnits
        );
        _fulfillWinner(requestId, selectedMonk);
        _deliverOwnerSync(roundId, selectedMonk, nftOwner, 1);
    }

    function _prepareRoundWithMirroredOwner(
        uint256 selectedMonk,
        uint256 donorAWinningUnits,
        uint256 donorBWinningUnits
    ) internal returns (uint256 roundId, uint256 requestId) {
        roundId = 1;
        _deliverTokenOwnerMirror(selectedMonk, nftOwner, 1);
        requestId = _fillAllMonks(
            selectedMonk,
            donorAWinningUnits,
            donorBWinningUnits
        );
        _fulfillWinner(requestId, selectedMonk);
    }

    function _expectOnlyMultisigRevert(bytes memory data) internal {
        vm.expectRevert(abi.encodeWithSelector(CyberTempleDonations.NotMultisig.selector));
        (bool ok, ) = address(donations).call(data);
        ok;
    }
}
