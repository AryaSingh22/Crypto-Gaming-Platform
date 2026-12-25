import { 
  createPublicClient, 
  createWalletClient, 
  http, 
  getContract,
  type PublicClient,
  type WalletClient,
  type Address
} from 'viem';
import { privateKeyToAccount } from 'viem/accounts';
import { foundry as localhost } from 'viem/chains';
import * as fs from 'fs';
import * as path from 'path';

// 1. Setup local Anvil accounts
export const DEPLOYER_PRIVATE_KEY = '0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80';
export const PLAYER1_PRIVATE_KEY = '0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d';
export const PLAYER2_PRIVATE_KEY = '0x5de4111afa1a4b94908f83103eb1f1706367c2e68ca870fc3fb9a804cdab365a';
export const PLAYER3_PRIVATE_KEY = '0x7c852118294e51e653712a81e05800f419141751be58f605c371e15141b007a6';

export const deployerAccount = privateKeyToAccount(DEPLOYER_PRIVATE_KEY);
export const player1Account = privateKeyToAccount(PLAYER1_PRIVATE_KEY);
export const player2Account = privateKeyToAccount(PLAYER2_PRIVATE_KEY);
export const player3Account = privateKeyToAccount(PLAYER3_PRIVATE_KEY);

// 2. Setup RPC clients
const rpcUrl = 'http://127.0.0.1:8546';

export const publicClient = createPublicClient({
  chain: localhost,
  transport: http(rpcUrl),
});

export const getWalletClientForPrivateKey = (privateKey: `0x${string}`) => {
  return createWalletClient({
    account: privateKeyToAccount(privateKey),
    chain: localhost,
    transport: http(rpcUrl),
  });
};

export const deployerWallet = getWalletClientForPrivateKey(DEPLOYER_PRIVATE_KEY);
export const player1Wallet = getWalletClientForPrivateKey(PLAYER1_PRIVATE_KEY);
export const player2Wallet = getWalletClientForPrivateKey(PLAYER2_PRIVATE_KEY);
export const player3Wallet = getWalletClientForPrivateKey(PLAYER3_PRIVATE_KEY);

// 3. Helper to load ABI dynamically from compiled out directory to avoid TypeScript imports issues
export function loadAbi(contractName: string): any {
  const artifactPath = path.resolve(__dirname, `../../out/${contractName}.sol/${contractName}.json`);
  if (!fs.existsSync(artifactPath)) {
    throw new Error(`Artifact not found for ${contractName} at ${artifactPath}. Make sure to compile first.`);
  }
  const fileContent = fs.readFileSync(artifactPath, 'utf8');
  const artifact = JSON.parse(fileContent);
  return artifact.abi;
}

// 4. Helper to load deployments
export interface Deployment {
  chainId: number;
  network: string;
  contracts: {
    VRFCoordinatorV2_5Mock: Address;
    GameToken: Address;
    GamePass: Address;
    PrizePool: Address;
    CoinFlip: Address;
    Lottery: Address;
    PvPBetting: Address;
    StakingPool: Address;
    NFTMarketplace: Address;
    PassUpgrade: Address;
    ReferralSystem: Address;
    MonitoringSystem: Address;
  };
  deployedAt?: number;
}

export function loadDeployment(): Deployment {
  const deploymentPath = path.resolve(__dirname, '../../deployments/anvil-local.json');
  if (!fs.existsSync(deploymentPath)) {
    throw new Error(`Deployment file not found at ${deploymentPath}. Please run the deployment script first.`);
  }
  const fileContent = fs.readFileSync(deploymentPath, 'utf8');
  return JSON.parse(fileContent);
}

// 5. Connect to deployed contracts
export function getContracts(wallet?: WalletClient) {
  const deployment = loadDeployment();
  const client = wallet || deployerWallet;

  return {
    vrfCoordinator: getContract({
      address: deployment.contracts.VRFCoordinatorV2_5Mock,
      abi: loadAbi('VRFCoordinatorV2_5Mock'),
      client: { public: publicClient, wallet: client }
    }) as any,
    gameToken: getContract({
      address: deployment.contracts.GameToken,
      abi: loadAbi('GameToken'),
      client: { public: publicClient, wallet: client }
    }) as any,
    gamePass: getContract({
      address: deployment.contracts.GamePass,
      abi: loadAbi('GamePass'),
      client: { public: publicClient, wallet: client }
    }) as any,
    prizePool: getContract({
      address: deployment.contracts.PrizePool,
      abi: loadAbi('PrizePool'),
      client: { public: publicClient, wallet: client }
    }) as any,
    coinFlip: getContract({
      address: deployment.contracts.CoinFlip,
      abi: loadAbi('CoinFlip'),
      client: { public: publicClient, wallet: client }
    }) as any,
    lottery: getContract({
      address: deployment.contracts.Lottery,
      abi: loadAbi('Lottery'),
      client: { public: publicClient, wallet: client }
    }) as any,
    pvpBetting: getContract({
      address: deployment.contracts.PvPBetting,
      abi: loadAbi('PvPBetting'),
      client: { public: publicClient, wallet: client }
    }) as any,
    stakingPool: getContract({
      address: deployment.contracts.StakingPool,
      abi: loadAbi('StakingPool'),
      client: { public: publicClient, wallet: client }
    }) as any,
    nftMarketplace: getContract({
      address: deployment.contracts.NFTMarketplace,
      abi: loadAbi('NFTMarketplace'),
      client: { public: publicClient, wallet: client }
    }) as any,
    passUpgrade: getContract({
      address: deployment.contracts.PassUpgrade,
      abi: loadAbi('PassUpgrade'),
      client: { public: publicClient, wallet: client }
    }) as any,
    referralSystem: getContract({
      address: deployment.contracts.ReferralSystem,
      abi: loadAbi('ReferralSystem'),
      client: { public: publicClient, wallet: client }
    }) as any,
    monitoringSystem: getContract({
      address: deployment.contracts.MonitoringSystem,
      abi: loadAbi('MonitoringSystem'),
      client: { public: publicClient, wallet: client }
    }) as any
  };
}
