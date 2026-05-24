// SPDX-License-Identifier: MIT

pragma solidity 0.8.28;

import {Script, console2} from "forge-std/Script.sol";
import {ZaAccountAbstraction} from "../src/ZaAccountAbstraction.sol";
import {HelperConfig} from "./HelperConfig.s.sol";

contract DeployZaAccountAbstraction is Script {
    function run() public returns (ZaAccountAbstraction, HelperConfig) {
        // 1. Initialize the configuration:
        HelperConfig helperConfig = new HelperConfig();
        HelperConfig.NetworkConfig memory config = helperConfig.getConfig();
        // 2. The last line of defense:
        require(
            config.account != address(0),
            "Deployer: Owner can NOT be the zero address"
        );
        // 3. Beginning the transaction and deploying the contract:
        // Passing config.account tells Anvil to use that specific account for testing
        // On live networks this uses the private key from the command line/.env file
        vm.startBroadcast(config.account);
        ZaAccountAbstraction zaAccountAbstraction = new ZaAccountAbstraction(
            config.entryPoint,
            config.dailyLimit,
            config.guardian,
            config.recoveryKey
        );
        vm.stopBroadcast();
        // 4. Log the results to the terminal:
        console2.log(
            "ZaAccountAbstraction deployed to:",
            address(zaAccountAbstraction)
        );
        console2.log("Owner of the account:", config.account);

        return (zaAccountAbstraction, helperConfig);
    }
}
