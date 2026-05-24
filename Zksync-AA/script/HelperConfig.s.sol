// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script} from "forge-std/Script.sol";

contract HelperConfig is Script {
    error HelperConfig__InvalidChainId();

    struct NetworkConfig {
        address entryPoint;
        address owner;
        address guardian;
        address recoveryKey;
        uint256 dailyLimit;
    }

    NetworkConfig public activeNetworkConfig;

    uint256 constant ZKSYNC_SEPOLIA_CHAIN_ID = 300;
    uint256 constant ZKSYNC_MAINNET_CHAIN_ID = 324;

    constructor() {
        if (block.chainid == ZKSYNC_SEPOLIA_CHAIN_ID) {
            activeNetworkConfig = getZkSyncSepoliaConfig();
        } else if (block.chainid == ZKSYNC_MAINNET_CHAIN_ID) {
            activeNetworkConfig = getZkSyncMainnetConfig();
        } else {
            activeNetworkConfig = getOrCreateAnvilConfig();
        }
    }

    /* * ADD THIS FUNCTION BELOW
     */
    function getConfig() public view returns (NetworkConfig memory) {
        return activeNetworkConfig;
    }

    function getZkSyncSepoliaConfig()
        public
        pure
        returns (NetworkConfig memory)
    {
        return
            NetworkConfig({
                entryPoint: address(0),
                owner: address(0),
                guardian: address(0),
                recoveryKey: address(0),
                dailyLimit: 1 ether
            });
    }

    function getZkSyncMainnetConfig()
        public
        pure
        returns (NetworkConfig memory)
    {
        return
            NetworkConfig({
                entryPoint: address(0),
                owner: address(0),
                guardian: address(0),
                recoveryKey: address(0),
                dailyLimit: 1 ether
            });
    }

    function getOrCreateAnvilConfig()
        public
        pure
        returns (NetworkConfig memory)
    {
        return
            NetworkConfig({
                entryPoint: 0x0000000000000000000000000000000000008001, // The magic address for the zkSync Bootloader
                owner: 0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266,
                guardian: 0x70997970C51812dc3A010C7d01b50e0d17dc79C8,
                recoveryKey: 0x3C44CdDdB6a900fa2b585dd299e03d12FA4293BC,
                dailyLimit: 1 ether
            });
    }
}
