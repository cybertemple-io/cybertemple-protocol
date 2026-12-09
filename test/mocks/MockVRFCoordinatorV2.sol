// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

import "../../contracts/interfaces/VRFV2PlusClient.sol";
import "../../contracts/interfaces/VRFConsumerBaseV2Plus.sol";

contract MockVRFCoordinatorV2Plus is IVRFCoordinatorV2Plus {
    struct Request {
        address requester;
        bytes32 keyHash;
        uint256 subId;
        uint16 confirmations;
        uint32 callbackGasLimit;
        uint32 numWords;
        bool nativePayment;
    }

    uint256 public nextRequestId = 1;
    uint256 public lastRequestId;
    mapping(uint256 => Request) public requests;

    event RandomWordsRequested(
        uint256 indexed requestId,
        address indexed requester,
        bytes32 keyHash,
        uint256 subId,
        uint16 confirmations,
        uint32 callbackGasLimit,
        uint32 numWords
    );

    function requestRandomWords(
        VRFV2PlusClient.RandomWordsRequest calldata req
    ) external returns (uint256 requestId) {
        requestId = nextRequestId++;
        lastRequestId = requestId;
        requests[requestId] = Request({
            requester: msg.sender,
            keyHash: req.keyHash,
            subId: req.subId,
            confirmations: req.requestConfirmations,
            callbackGasLimit: req.callbackGasLimit,
            numWords: req.numWords,
            nativePayment: true // default for mock
        });

        emit RandomWordsRequested(
            requestId,
            msg.sender,
            req.keyHash,
            req.subId,
            req.requestConfirmations,
            req.callbackGasLimit,
            req.numWords
        );
    }

    function fulfillRequest(
        address consumer,
        uint256 requestId,
        uint256 randomWord
    ) external {
        uint256[] memory words = new uint256[](1);
        words[0] = randomWord;
        VRFConsumerBaseV2Plus(consumer).rawFulfillRandomWords(requestId, words);
    }
}
