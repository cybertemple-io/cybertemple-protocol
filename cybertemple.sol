// SPDX-License-Identifier: MIT
/*
  01000011 01111001 01100010 01100101 01110010 01010100 01100101 01101101 01110000 01101100 01100101
 |   ██████╗██╗   ██╗██████╗ ███████╗██████╗ ████████╗███████╗███╗   ███╗██████╗ ██╗     ███████╗  |
 |  ██╔════╝╚██╗ ██╔╝██╔══██╗██╔════╝██╔══██╗╚══██╔══╝██╔════╝████╗ ████║██╔══██╗██║     ██╔════╝  |
 |  ██║      ╚████╔╝ ██████╔╝█████╗  ██████╔╝   ██║   █████╗  ██╔████╔██║██████╔╝██║     █████╗    |
 |  ██║       ╚██╔╝  ██╔══██╗██╔══╝  ██╔══██╗   ██║   ██╔══╝  ██║╚██╔╝██║██╔═══╝ ██║     ██╔══╝    |
 |  ╚██████╗   ██║   ██████╔╝███████╗██║  ██║   ██║   ███████╗██║ ╚═╝ ██║██║     ███████╗███████╗  |
 |   ╚═════╝   ╚═╝   ╚═════╝ ╚══════╝╚═╝  ╚═╝   ╚═╝   ╚══════╝╚═╝     ╚═╝╚═╝     ╚══════╝╚══════╝  |
  01000011 01111001 01100010 01100101 01110010 01010100 01100101 01101101 01110000 01101100 01100101
*/
pragma solidity ^0.8.34;

import {ERC721 as ERC7215} from "@openzeppelin5/token/ERC721/ERC721.sol";
import {
    ERC721Enumerable as ERC721Enumerable5
} from "@openzeppelin5/token/ERC721/extensions/ERC721Enumerable.sol";
import {ERC2981 as ERC29815} from "@openzeppelin5/token/common/ERC2981.sol";
import {Ownable as Ownable5} from "@openzeppelin5/access/Ownable.sol";
import {
    Ownable2Step as Ownable2Step5
} from "@openzeppelin5/access/Ownable2Step.sol";
import {
    ReentrancyGuard as ReentrancyGuard5
} from "@openzeppelin5/utils/ReentrancyGuard.sol";
import {Address as Address5} from "@openzeppelin5/utils/Address.sol";
import {Strings as Strings5} from "@openzeppelin5/utils/Strings.sol";

interface IOwnerMirrorSyncModule {
    function syncOwner(
        uint256 tokenId,
        address tokenOwner,
        address payable refundAddress
    ) external payable returns (uint256 spentNativeFee);

    function previewOwnerSync(
        uint256 tokenId,
        address tokenOwner
    )
        external
        view
        returns (
            uint256 sendNonce,
            bytes32 payloadHash,
            uint256 nativeFee,
            uint256 zroFee
        );

    function setSyncEndpoint(address endpoint) external;
    function addRemoteChain(uint32 remoteChainId, bytes32 receiver) external;
    function addRemoteChainAsAddress(
        uint32 remoteChainId,
        address receiver
    ) external;
    function removeRemoteChain(uint32 remoteChainId) external;
    function getRemoteChainIds() external view returns (uint32[] memory);
    function getRemoteChainCount() external view returns (uint256);
    function setSyncReceiveGas(uint256 newGas) external;
    function setSyncDelegate(address delegate) external;
    function syncOptions() external view returns (bytes memory);
    function syncEndpoint() external view returns (address);
    function remoteReceivers(
        uint32 remoteChainId
    ) external view returns (bytes32);
    function remoteChainIds(uint256 index) external view returns (uint32);
    function syncReceiveGas() external view returns (uint256);
    function nextOwnerSyncNonce() external view returns (uint256);
}

contract CyberTemple is
    ERC721Enumerable5,
    ERC29815,
    ReentrancyGuard5,
    Ownable2Step5
{
    using Address5 for address payable;
    using Strings5 for uint256;

    uint256 public constant MAX_SUPPLY = 10000;
    uint256 public constant PRICE = 31415926535897932;
    uint256 public constant TOKEN_OWNER_SYNC_ROUND_ID = 0;
    uint256 public constant MIN_SYNC_RECEIVE_GAS = 250_000;
    uint256 public constant MAX_SLOGAN_LENGTH = 280;

    error ZeroAddress();
    error InvalidTokenId();
    error NotApprovedOrOwner();
    error SyncNotConfigured();
    error InsufficientSyncFee(uint256 provided, uint256 requiredFee);

    event OwnerSyncModuleUpdated(
        address indexed previousModule,
        address indexed newModule
    );
    event SloganWritten(uint256 indexed tokenId, string slogan);

    string private customBaseURI;
    bool public saleIsActive = false;
    uint256 public totalMinted;
    address public ownerSyncModule;

    mapping(uint256 => bytes) private slogan;

    constructor(
        string memory customBaseURI_
    ) ERC7215("CyberTemple", "CYBERTEMPLE") Ownable5(msg.sender) {
        customBaseURI = customBaseURI_;
    }

    function mint() public payable nonReentrant {
        require(saleIsActive, "Sale Not Active");
        require(totalMinted < MAX_SUPPLY, "Exceeds max supply");

        totalMinted++;
        uint256 tokenId = totalMinted;
        uint256 mintPrice = _mintPrice(tokenId);
        (, , uint256 nativeFee, ) = previewOwnerSync(tokenId, msg.sender);
        uint256 requiredValue = mintPrice + nativeFee;
        if (msg.value < requiredValue) {
            revert InsufficientSyncFee(msg.value, requiredValue);
        }

        _mint(msg.sender, tokenId);

        _dispatchOwnerSync(tokenId, msg.sender, payable(msg.sender), nativeFee);
        _refundExcess(payable(msg.sender), msg.value - requiredValue);
    }

    function transferAndSync(
        address from,
        address to,
        uint256 tokenId
    ) external payable nonReentrant {
        _syncTransfer(from, to, tokenId, "", false, msg.value);
    }

    function safeTransferAndSync(
        address from,
        address to,
        uint256 tokenId
    ) external payable nonReentrant {
        _syncTransfer(from, to, tokenId, "", true, msg.value);
    }

    function safeTransferAndSync(
        address from,
        address to,
        uint256 tokenId,
        bytes calldata data
    ) external payable nonReentrant {
        _syncTransfer(from, to, tokenId, data, true, msg.value);
    }

    function syncOwnerToRemote(uint256 tokenId) external payable nonReentrant {
        address currentOwner = ownerOf(tokenId);
        if (!_isAuthorized(currentOwner, msg.sender, tokenId)) {
            revert NotApprovedOrOwner();
        }

        (, , uint256 nativeFee, ) = previewOwnerSync(tokenId, currentOwner);
        if (msg.value < nativeFee) {
            revert InsufficientSyncFee(msg.value, nativeFee);
        }

        _dispatchOwnerSync(
            tokenId,
            currentOwner,
            payable(msg.sender),
            nativeFee
        );
        _refundExcess(payable(msg.sender), msg.value - nativeFee);
    }

    function flipSaleState() public onlyOwner {
        saleIsActive = !saleIsActive;
    }

    function writeSlogan(uint256 _tokenId, string memory _slogan) external {
        require(ownerOf(_tokenId) == msg.sender, "It's not your Monk!");
        require(bytes(_slogan).length <= MAX_SLOGAN_LENGTH, "Slogan too long");
        slogan[_tokenId] = bytes(_slogan);
        emit SloganWritten(_tokenId, _slogan);
    }

    function getSlogan(uint256 _tokenId) external view returns (string memory) {
        return string(slogan[_tokenId]);
    }

    function setBaseURI(string memory customBaseURI_) external onlyOwner {
        customBaseURI = customBaseURI_;
    }

    function setOwnerSyncModule(address newModule) external onlyOwner {
        if (newModule == address(0)) revert ZeroAddress();
        address previousModule = ownerSyncModule;
        ownerSyncModule = newModule;
        emit OwnerSyncModuleUpdated(previousModule, newModule);
    }

    function setSyncEndpoint(address endpoint) external onlyOwner {
        _ownerSync().setSyncEndpoint(endpoint);
    }

    function addRemoteChain(
        uint32 remoteChainId,
        bytes32 receiver
    ) external onlyOwner {
        _ownerSync().addRemoteChain(remoteChainId, receiver);
    }

    function addRemoteChainAsAddress(
        uint32 remoteChainId,
        address receiver
    ) external onlyOwner {
        _ownerSync().addRemoteChainAsAddress(remoteChainId, receiver);
    }

    function removeRemoteChain(uint32 remoteChainId) external onlyOwner {
        _ownerSync().removeRemoteChain(remoteChainId);
    }

    function getRemoteChainIds() external view returns (uint32[] memory) {
        return _ownerSync().getRemoteChainIds();
    }

    function getRemoteChainCount() external view returns (uint256) {
        return _ownerSync().getRemoteChainCount();
    }

    function setSyncReceiveGas(uint256 newGas) external onlyOwner {
        _ownerSync().setSyncReceiveGas(newGas);
    }

    function setSyncDelegate(address delegate) external onlyOwner {
        _ownerSync().setSyncDelegate(delegate);
    }

    function syncOptions() public view returns (bytes memory) {
        return _ownerSync().syncOptions();
    }

    function previewOwnerSync(
        uint256 tokenId,
        address tokenOwner
    )
        public
        view
        returns (
            uint256 sendNonce,
            bytes32 payloadHash,
            uint256 nativeFee,
            uint256 zroFee
        )
    {
        return _ownerSync().previewOwnerSync(tokenId, tokenOwner);
    }

    function syncEndpoint() external view returns (address) {
        return _ownerSync().syncEndpoint();
    }

    function remoteReceivers(
        uint32 remoteChainId
    ) external view returns (bytes32) {
        return _ownerSync().remoteReceivers(remoteChainId);
    }

    function remoteChainIds(uint256 index) external view returns (uint32) {
        return _ownerSync().remoteChainIds(index);
    }

    function syncReceiveGas() external view returns (uint256) {
        return _ownerSync().syncReceiveGas();
    }

    function nextOwnerSyncNonce() external view returns (uint256) {
        return _ownerSync().nextOwnerSyncNonce();
    }

    function _mintPrice(uint256 tokenId) internal pure returns (uint256) {
        return (PRICE * 2 * (tokenId - 1)) / (MAX_SUPPLY - 1);
    }

    function getMintPrice(uint256 tokenId) external pure returns (uint256) {
        if (tokenId < 1 || tokenId > MAX_SUPPLY) revert InvalidTokenId();
        return _mintPrice(tokenId);
    }

    function _baseURI() internal view virtual override returns (string memory) {
        return customBaseURI;
    }

    function tokenURI(
        uint256 tokenId
    ) public view override(ERC7215) returns (string memory) {
        if (_ownerOf(tokenId) == address(0)) {
            revert InvalidTokenId();
        }
        return
            string(abi.encodePacked(_baseURI(), tokenId.toString(), ".json"));
    }

    function withdraw() external onlyOwner nonReentrant {
        payable(msg.sender).sendValue(address(this).balance);
    }

    function setDefaultRoyalty(
        address receiver,
        uint96 feeNumerator
    ) external onlyOwner {
        _setDefaultRoyalty(receiver, feeNumerator);
    }

    function setTokenRoyalty(
        uint256 tokenId,
        address receiver,
        uint96 feeNumerator
    ) external onlyOwner {
        _setTokenRoyalty(tokenId, receiver, feeNumerator);
    }

    function supportsInterface(
        bytes4 interfaceId
    ) public view override(ERC721Enumerable5, ERC29815) returns (bool) {
        return super.supportsInterface(interfaceId);
    }

    function _update(
        address to,
        uint256 tokenId,
        address auth
    ) internal virtual override(ERC721Enumerable5) returns (address) {
        address from = _ownerOf(tokenId);
        if (to != address(0) && to != from) {
            require(balanceOf(to) < 1, "Recipient already owns this NFT");
        }
        return super._update(to, tokenId, auth);
    }

    function _dispatchOwnerSync(
        uint256 tokenId,
        address tokenOwner,
        address payable refundAddress,
        uint256 nativeFee
    ) internal {
        _ownerSync().syncOwner{value: nativeFee}(
            tokenId,
            tokenOwner,
            refundAddress
        );
    }

    function _syncTransfer(
        address from,
        address to,
        uint256 tokenId,
        bytes memory data,
        bool safe,
        uint256 payment
    ) internal {
        (, , uint256 nativeFee, ) = previewOwnerSync(tokenId, to);
        if (payment < nativeFee) {
            revert InsufficientSyncFee(payment, nativeFee);
        }

        if (safe) {
            super.safeTransferFrom(from, to, tokenId, data);
        } else {
            super.transferFrom(from, to, tokenId);
        }

        _dispatchOwnerSync(tokenId, to, payable(msg.sender), nativeFee);
        _refundExcess(payable(msg.sender), payment - nativeFee);
    }

    function _refundExcess(
        address payable refundAddress,
        uint256 refundAmount
    ) internal {
        if (refundAmount > 0) {
            refundAddress.sendValue(refundAmount);
        }
    }

    function _ownerSync()
        internal
        view
        returns (IOwnerMirrorSyncModule module)
    {
        address moduleAddress = ownerSyncModule;
        if (moduleAddress == address(0)) revert SyncNotConfigured();
        module = IOwnerMirrorSyncModule(moduleAddress);
    }
}
