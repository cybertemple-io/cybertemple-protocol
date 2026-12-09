// SPDX-License-Identifier: MIT
pragma solidity ^0.8.34;

contract MockERC721Owner {
    mapping(uint256 => address) public owners;

    function setOwner(uint256 tokenId, address owner) external {
        owners[tokenId] = owner;
    }

    function burn(uint256 tokenId) external {
        owners[tokenId] = address(0);
    }

    function ownerOf(uint256 tokenId) external view returns (address) {
        address owner = owners[tokenId];
        require(owner != address(0), "ERC721: invalid token ID");
        return owner;
    }
}
