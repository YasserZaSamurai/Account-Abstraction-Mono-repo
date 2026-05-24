// SPDX-License-Identifier: MIT

pragma solidity 0.8.28;

import {Script, console2} from "forge-std/Script.sol";
import {
    EntryPoint
} from "lib/account-abstraction/contracts/core/EntryPoint.sol";

contract HelperConfig is Script {
    /*////////////////////////////////////////////////// Errors //////////////////////////////////////////////*/
    error HelperConfig__InvalidChainId();
    error HelperConfig__MainnetAddressesAreNotSet();

    struct NetworkConfig {
        address entryPoint;
        address account; // The owner
        address guardian;
        uint256 accountPrivateKey; //  Needed for local testing
        uint256 guardianPrivateKey; // Needed for localtesting
        address recoveryKey;
        uint256 dailyLimit;
    }

    /*////////////////////////////////////////////////// State Variables //////////////////////////////////////////////*/
    uint256 constant ETH_MAINNET_CHAIN_ID = 1;
    uint256 constant SEPOLIA_ETH_CHAIN_ID = 11155111;
    uint256 constant ZKSYNC_MAINNET_CHAIN_ID = 324;
    uint256 constant ZKSYNC_SEPOLIA_CHAIN_ID = 300;
    uint256 constant LOCAL_HOST_CHAIN_ID = 31337;

    // EntryPoint address:
    address constant ENTRY_POINT_ADDRESS =
        0x5FF137D4b0FDCD49DcA30c7CF57E578a026d2789;
    // Daily limit:
    uint256 constant DAILY_LIMIT = 0.1 ether;
    // Burner wallet for testing:
    address constant BURNER_WALLET = 0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266;

    NetworkConfig public localNetworkConfig;
    mapping(uint256 chainId => NetworkConfig) public networkConfigs;

    constructor() {
        networkConfigs[ETH_MAINNET_CHAIN_ID] = getEthMainnetConfig();
        networkConfigs[SEPOLIA_ETH_CHAIN_ID] = getSepoliaEthConfig();
        networkConfigs[ZKSYNC_SEPOLIA_CHAIN_ID] = getZksyncConfig();
        networkConfigs[ZKSYNC_MAINNET_CHAIN_ID] = getZksyncMainnetConfig();
    }

    /*////////////////////////////////////////////////// Public function //////////////////////////////////////////////*/
    function getConfig() public returns (NetworkConfig memory) {
        return getConfigByChainId(block.chainid);
    }

    function getConfigByChainId(
        uint256 chainId
    ) public returns (NetworkConfig memory) {
        if (chainId == LOCAL_HOST_CHAIN_ID) {
            return getOrCreateAnvilNetworkConfig();
        }
        NetworkConfig memory config = networkConfigs[chainId];
        if (
            chainId == ETH_MAINNET_CHAIN_ID ||
            chainId == ZKSYNC_MAINNET_CHAIN_ID
        ) {
            if (
                config.account == address(0) ||
                config.guardian == address(0) ||
                config.recoveryKey == address(0)
            ) {
                revert HelperConfig__MainnetAddressesAreNotSet();
            }
        }
        if (config.account != address(0)) {
            return config;
        } else {
            revert HelperConfig__InvalidChainId();
        }
    }

    /*////////////////////////////////////////////////// Configs ///////////////////////////////////////////////*/
    function getEthMainnetConfig() public view returns (NetworkConfig memory) {
        return
            NetworkConfig({
                entryPoint: ENTRY_POINT_ADDRESS,
                // Using placeholders for now, but ready for .env integration
                account: 0x0000000000000000000000000000000000000000,
                guardian: 0x0000000000000000000000000000000000000000,
                accountPrivateKey: 0, // Not needed
                guardianPrivateKey: 0, // Not needed
                recoveryKey: 0x0000000000000000000000000000000000000000,
                dailyLimit: 0.05 ether // Conservative limit for Mainnet
            });
    }

    function getZksyncMainnetConfig()
        public
        view
        returns (NetworkConfig memory)
    {
        return
            NetworkConfig({
                entryPoint: address(0), // zkSync uses Native AA
                account: 0x0000000000000000000000000000000000000000,
                guardian: 0x0000000000000000000000000000000000000000,
                accountPrivateKey: 0, // Not needed
                guardianPrivateKey: 0, // Not needed
                recoveryKey: 0x0000000000000000000000000000000000000000,
                dailyLimit: 0.05 ether // Conservative limit for Mainnet
            });
    }
    // Nb.: Mainnet functions & Sepolia function are view as we will use vm.envAddress cheatcode to get the addresses so this needs to be able to view them.

    function getSepoliaEthConfig() public view returns (NetworkConfig memory) {
        return
            NetworkConfig({
                entryPoint: ENTRY_POINT_ADDRESS,
                account: vm.envAddress("My_SEPOLIA_ADDRESS"),
                guardian: BURNER_WALLET,
                accountPrivateKey: 0, // Not needed
                guardianPrivateKey: 0, // Not needed
                recoveryKey: BURNER_WALLET,
                dailyLimit: DAILY_LIMIT
            });
    }

    function getZksyncConfig() public view returns (NetworkConfig memory) {
        return
            NetworkConfig({
                entryPoint: address(0), // zkSync uses Native AA
                account: BURNER_WALLET,
                guardian: BURNER_WALLET,
                accountPrivateKey: 0, // Not needed
                guardianPrivateKey: 0, // Not needed
                recoveryKey: BURNER_WALLET,
                dailyLimit: DAILY_LIMIT
            });
    }

    function getOrCreateAnvilNetworkConfig()
        public
        returns (NetworkConfig memory)
    {
        if (localNetworkConfig.account != address(0)) {
            return localNetworkConfig;
        }

        console2.log("Deploying mock EntryPoint for local testing:D");
        vm.startBroadcast();
        EntryPoint entryPoint = new EntryPoint();
        vm.stopBroadcast();

        localNetworkConfig = NetworkConfig({
            entryPoint: address(entryPoint),
            account: 0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266, // Anvil account 1
            guardian: 0x70997970C51812dc3A010C7d01b50e0d17dc79C8, // Anvil account 2
            accountPrivateKey: 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80, // Anvil private key for account 1
            guardianPrivateKey: 0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d, // Anvil private key for account 2
            recoveryKey: 0x3C44CdDdB6a900fa2b585dd299e03d12FA4293BC, // Anvil account 3
            dailyLimit: DAILY_LIMIT
        });
        return localNetworkConfig;
    }
}
