// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {
    FunctionsClient
} from "@chainlink/contracts/src/v0.8/functions/v1_0_0/FunctionsClient.sol";

import {
    FunctionsRequest
} from "@chainlink/contracts/src/v0.8/functions/v1_0_0/libraries/FunctionsRequest.sol";

contract TVLValueProvider is FunctionsClient {
    using FunctionsRequest for FunctionsRequest.Request;

    uint256 public latestTVL;
    bytes32 public lastRequestId;

    address public owner;
    bytes32 public constant DON_ID =
        0x66756e2d657468657265756d2d7365706f6c69612d3100000000000000000000;
    event TVLUpdated(uint256 newTVL);

    modifier onlyOwner() {
        require(msg.sender == owner, "Not owner");
        _;
    }

    constructor(address router) FunctionsClient(router) {
        owner = msg.sender;
    }

    function requestTVL(
        string memory source,
        bytes memory encryptedSecrets,
        uint64 subscriptionId,
        uint32 gasLimit
    ) external onlyOwner returns (bytes32) {
        FunctionsRequest.Request memory req;

        req.initializeRequest(
            FunctionsRequest.Location.Inline,
            FunctionsRequest.CodeLanguage.JavaScript,
            source
        );

        if (encryptedSecrets.length > 0) {
            req.addSecretsReference(encryptedSecrets);
        }

        bytes32 requestId = _sendRequest(
            req.encodeCBOR(),
            subscriptionId,
            gasLimit,
            DON_ID // donId (MVP)
        );

        lastRequestId = requestId;

        return requestId;
    }

    // IMPORTANT: override fulfillRequest (NOT _fulfillRequest)
    function fulfillRequest(
        bytes32 requestId,
        bytes memory response,
        bytes memory err
    ) internal override {
        require(requestId == lastRequestId, "Unexpected request");
        require(err.length == 0, "Request error");

        uint256 tvl = abi.decode(response, (uint256));
        latestTVL = tvl;

        emit TVLUpdated(tvl);
    }

    function getValue() external view returns (uint256) {
        return latestTVL;
    }
}
