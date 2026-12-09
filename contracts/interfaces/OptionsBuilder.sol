// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

/// @notice Minimal OptionsBuilder helper for LayerZero V2.
///         Produces the `options` bytes expected by MessagingParams.
///         Only lzReceive gas option (type 3, option type 1) is implemented
///         — sufficient for owner-sync sends.
library OptionsBuilder {
    /// @dev Header: options type 3 (executor options).
    bytes private constant OPTIONS_TYPE3_HEADER = hex"0003";

    /// @notice Create a new options buffer with the type-3 header.
    function newOptions() internal pure returns (bytes memory) {
        return OPTIONS_TYPE3_HEADER;
    }

    /// @notice Append an executor lzReceive gas+value option.
    /// @param _options  Existing options buffer (must start with type-3 header).
    /// @param _gas      Gas limit for the destination lzReceive() call.
    /// @param _value    Native value to forward to lzReceive() (usually 0).
    function addExecutorLzReceiveOption(
        bytes memory _options,
        uint128 _gas,
        uint128 _value
    ) internal pure returns (bytes memory) {
        // Worker ID = 0x01 (executor), option type = 0x01 (lzReceive)
        if (_value == 0) {
            // Size = 16 bytes (gas only)
            return abi.encodePacked(
                _options,
                uint8(0x01),   // worker id
                uint16(17),    // option length = 1 (type) + 16 (gas)
                uint8(0x01),   // option type (lzReceive)
                _gas
            );
        } else {
            // Size = 32 bytes (gas + value)
            return abi.encodePacked(
                _options,
                uint8(0x01),   // worker id
                uint16(33),    // option length = 1 (type) + 16 (gas) + 16 (value)
                uint8(0x01),   // option type (lzReceive)
                _gas,
                _value
            );
        }
    }
}
