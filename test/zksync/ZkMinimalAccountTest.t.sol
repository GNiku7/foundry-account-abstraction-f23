// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {ZkMinimalAccount} from "src/zksync/ZkMinimalAccount.sol";

// OZ Imports
import {ERC20Mock} from "@openzeppelin/contracts/mocks/token/ERC20Mock.sol";
import {MessageHashUtils} from "@openzeppelin/contracts/utils/cryptography/MessageHashUtils.sol";
// Era Imports

import {Transaction, MemoryTransactionHelper} from "lib/foundry-era-contracts/src/system-contracts/contracts/libraries/MemoryTransactionHelper.sol";
import {BOOTLOADER_FORMAL_ADDRESS} from "lib/foundry-era-contracts/src/system-contracts/contracts/Constants.sol";
import {ACCOUNT_VALIDATION_SUCCESS_MAGIC} from "lib/foundry-era-contracts/src/system-contracts/contracts/interfaces/IAccount.sol";

// OZ Imports

// Assume minimalAccount is an instance of the account abstraction contract
// Assume usdc is an instance of ERC20Mock
// Assume AMOUNT is a constant uint256

contract ZkMinimalAccountTest is Test {
    using MessageHashUtils for bytes32;

    ZkMinimalAccount minimalAccount;
    ERC20Mock usdc;
    address randomuser = makeAddr("randomuser");

    uint256 constant AMOUNT = 1e18;
    bytes32 constant EMPTY_BYTES32 = bytes32(0);
    // Hardcoded default Anvil private key for testing
    address constant ANVIL_DEFAULT_ACCOUNT = 0x70997970C51812dc3A010C7d01b50e0d17dc79C8;

    function setUp() public {
        minimalAccount = new ZkMinimalAccount(); // Deploy the account contract

        // CRITICAL: Transfer ownership to the Anvil default account whose private key we use for signing. This ensures that `signer == owner()` check passes inside the account's validation logic.
        minimalAccount.transferOwnership(ANVIL_DEFAULT_ACCOUNT);

        usdc = new ERC20Mock(); // Deploy a mock ERC20 token for transaction data

        // CRITICAL: Deal ETH to the minimalAccount. The ZkMinimalAccount's validateTransaction checks if the account has enough balance to cover potential fees (derived from transaction gas parameters).
        vm.deal(address(minimalAccount), AMOUNT);
    }

    function testZkOwnerCanExecuteCommands() public {
        // Arrange
        address dest = address(usdc); // Target contract for the internal call (USDC token)
        uint256 value = 0; // ETH value to send with the internal call (0 for token operations)
        // Prepare the function call data to mint USDC to the minimalAccount.
        // This calls usdc.mint(address(minimalAccount), AMOUNT)
        bytes memory functionData = abi.encodeWithSelector(ERC20Mock.mint.selector, address(minimalAccount), AMOUNT);

        // Create the zkSync-specific transaction structure.
        // _createUnsignedTransaction is a helper function.
        // The `Transaction` struct can be large, contributing to "stack too deep" errors.
        Transaction memory transaction = _createUnsignedTransaction(
            minimalAccount.owner(), // 'from' is the AA contract itself, initiated by its owner
            113, // transactionType (e.g., 0x71 or 113 for EIP712_TX_TYPE on zkSync)
            dest, // 'to' is the USDC contract address
            value, // ETH value
            functionData // Data for the USDC mint call
        );

        // Act
        // Simulate the next transaction as being sent by the owner of the minimalAccount.
        vm.prank(minimalAccount.owner());
        // The owner calls executeTransaction on their account abstraction contract.
        minimalAccount.executeTransaction(
            EMPTY_BYTES32, // _txHash (placeholder, may not be strictly validated in all AA implementations for owner calls)
            EMPTY_BYTES32, // _suggestedSignedHash (placeholder)
            transaction
        );

        // Assert
        // Check if the minimalAccount now has the minted USDC tokens.
        assertEq(usdc.balanceOf(address(minimalAccount)), AMOUNT);
    }

    function testNonOwnerCannotExecuteCommands() public {
        address dest = address(usdc);
        uint256 value = 0;
        bytes memory functionData = abi.encodeWithSelector(ERC20Mock.mint.selector, address(minimalAccount), AMOUNT);

        Transaction memory transaction = _createUnsignedTransaction(
            minimalAccount.owner(),
            113,
            dest,
            value,
            functionData
        );
        
        vm.prank(randomuser);
        vm.expectRevert(ZkMinimalAccount.ZkMinimalAccount__NotFromBootLoaderOrOwner.selector);
        minimalAccount.executeTransaction(EMPTY_BYTES32, EMPTY_BYTES32, transaction);
    }

    function testZkValidateTransaction() public {
        // Arrange
        address dest = address(usdc);
        uint256 value = 0;
        bytes memory functionData = abi.encodeWithSelector(ERC20Mock.mint.selector, address(minimalAccount), AMOUNT);
        Transaction memory transaction = 
            _createUnsignedTransaction(minimalAccount.owner(), 113, dest, value, functionData);
            // Sign the transaction using a new helper
        transaction = _signTransaction(transaction);
        
        // Act
        // Simulate the call originating from the Bootloader
        vm.prank(BOOTLOADER_FORMAL_ADDRESS);
        // The first two arguments (_txHash, _suggestedSignedHash) are passed as EMPTY_BYTES32 as they are not central to this basic signature validation test.
        bytes4 magic = minimalAccount.validateTransaction(EMPTY_BYTES32, EMPTY_BYTES32, transaction);

        // Assert
        assertEq(magic, ACCOUNT_VALIDATION_SUCCESS_MAGIC);

    }

    /*//////////////////////////////////////////////////////////////
                                HELPERS
    //////////////////////////////////////////////////////////////*/
    function _signTransaction(Transaction memory transaction) internal view returns (Transaction memory) {
        // 1. Encode the transaction hash for signing. MemoryTransactionHelper.encodeHash is specific to zkSync transaction structures
        bytes32 unsignedTransactionHash = MemoryTransactionHelper.encodeHash(transaction);
        // 2. Convert to Ethereum standard signed message hash format. This ensures compatibility with vm.sign, which expects an EIP-191 prefixed hash.
        // bytes32 digest = unsignedTransactionHash.toEthSignedMessageHash();

        // 3. Sign the digest using vm.sign and the known private key
        uint8 v;
        bytes32 r; 
        bytes32 s;
        uint256 ANVIL_DEFAULT_KEY = 0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d;
        (v, r, s) = vm.sign(ANVIL_DEFAULT_KEY, unsignedTransactionHash);
        // 4. Create a mutable copy of the transaction to add the signature
        Transaction memory signedTransaction = transaction;
        // 5. Pack the signature components (r, s, v) into the signature field. The order r, s, v is a common convention.
        signedTransaction.signature = abi.encodePacked(r, s, v);
        return signedTransaction;
    }

    function _createUnsignedTransaction(
        address from, 
        uint8 transactionType, 
        address to, 
        uint256 value, 
        bytes memory data
    ) internal view returns(Transaction memory) {
        // Fetch the nonce for the 'minimalAccount' (our smart contract account)
        // Note: vm.getNonce is a Foundry cheatcode. In a real zkSync environment, you'd query the NonceHolder system contract.
        uint256 nonce = vm.getNonce(address(minimalAccount));
        bytes32[] memory factoryDeps = new bytes32[](0);
        return Transaction({
            txType: transactionType, // type 113 (0x71).
            from: uint256(uint160(from)),
            to: uint256(uint160(to)),
            gasLimit: 16777216,
            gasPerPubdataByteLimit: 16777216,
            maxFeePerGas: 16777216,
            maxPriorityFeePerGas: 16777216,
            paymaster: 0,
            nonce: nonce,
            value: value,
            reserved: [uint256(0), uint256(0), uint256(0), uint256(0)],
            data: data,
            signature: hex"",
            factoryDeps: factoryDeps,
            paymasterInput: hex"",
            reservedDynamic: hex""
        });
    }
}

