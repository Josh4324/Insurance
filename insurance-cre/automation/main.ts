import {
  CronCapability,
  EVMClient,
  handler,
  Runner,
  type Runtime,
  encodeCallMsg,
  LATEST_BLOCK_NUMBER,
  prepareReportRequest,
} from "@chainlink/cre-sdk";
import {
  encodeFunctionData,
  decodeFunctionResult,
  encodeAbiParameters,
  toHex,
  type Address,
  type Hex,
} from "viem";

export type Config = {
  schedule: string;
  triggerManagerAddress: Address;
  chainSelectorName: keyof typeof EVMClient.SUPPORTED_CHAIN_SELECTORS;
  callerAddress: Address;
};

const TRIGGER_MANAGER_ABI = [
  {
    name: "totalTriggers",
    type: "function",
    stateMutability: "view",
    inputs: [],
    outputs: [{ name: "count", type: "uint256" }],
  },
  {
    name: "triggers",
    type: "function",
    stateMutability: "view",
    inputs: [{ name: "id", type: "uint256" }],
    outputs: [
      { name: "pool", type: "address" },
      { name: "triggerType", type: "uint8" },
      { name: "source", type: "address" },
      { name: "threshold", type: "uint256" },
      { name: "triggered", type: "bool" },
      { name: "triggeredAt", type: "uint256" },
    ],
  },
  {
    name: "performUpkeep",
    type: "function",
    stateMutability: "nonpayable",
    inputs: [{ name: "performData", type: "bytes" }],
    outputs: [],
  },
] as const;

const AGGREGATOR_ABI = [
  {
    name: "latestRoundData",
    type: "function",
    stateMutability: "view",
    inputs: [],
    outputs: [
      { name: "roundId", type: "uint80" },
      { name: "answer", type: "int256" },
      { name: "startedAt", type: "uint256" },
      { name: "updatedAt", type: "uint256" },
      { name: "answeredInRound", type: "uint80" },
    ],
  },
] as const;

const VALUE_PROVIDER_ABI = [
  {
    name: "getValue",
    type: "function",
    stateMutability: "view",
    inputs: [],
    outputs: [{ name: "value", type: "uint256" }],
  },
] as const;

const ONE_HOUR_MS = 3600 * 1000;

function contractCall(
  evmClient: EVMClient,
  runtime: Runtime<Config>,
  to: Address,
  data: Hex,
): Uint8Array {
  return evmClient
    .callContract(runtime, {
      call: encodeCallMsg({ from: runtime.config.callerAddress, to, data }),
      blockNumber: LATEST_BLOCK_NUMBER,
    })
    .result().data;
}

// Mirrors TriggerManager._evaluate for PRICE_BELOW
function evaluatePriceBelow(
  evmClient: EVMClient,
  runtime: Runtime<Config>,
  source: Address,
  threshold: bigint,
): boolean {
  const raw = contractCall(
    evmClient,
    runtime,
    source,
    encodeFunctionData({ abi: AGGREGATOR_ABI, functionName: "latestRoundData" }),
  );

  const result = decodeFunctionResult({
    abi: AGGREGATOR_ABI,
    functionName: "latestRoundData",
    data: toHex(raw),
  });

  const roundId = result[0];
  const answer = result[1];
  const updatedAt = result[3];
  const answeredInRound = result[4];

  const nowMs = runtime.now().getTime();
  const updatedAtMs = Number(updatedAt) * 1000;

  if (answer <= 0n || answeredInRound < roundId || nowMs - updatedAtMs > ONE_HOUR_MS) {
    return false;
  }

  return BigInt(answer) < threshold;
}

// Mirrors TriggerManager._evaluate for VALUE_BELOW
function evaluateValueBelow(
  evmClient: EVMClient,
  runtime: Runtime<Config>,
  source: Address,
  threshold: bigint,
): boolean {
  const raw = contractCall(
    evmClient,
    runtime,
    source,
    encodeFunctionData({ abi: VALUE_PROVIDER_ABI, functionName: "getValue" }),
  );

  const value = decodeFunctionResult({
    abi: VALUE_PROVIDER_ABI,
    functionName: "getValue",
    data: toHex(raw),
  });

  return value < threshold;
}

export const onCronTrigger = (runtime: Runtime<Config>): string => {
  const { triggerManagerAddress, chainSelectorName } = runtime.config;
  const evmClient = new EVMClient(EVMClient.SUPPORTED_CHAIN_SELECTORS[chainSelectorName]);

  // Mirrors checkUpkeep: read total pool count
  const totalRaw = contractCall(
    evmClient,
    runtime,
    triggerManagerAddress,
    encodeFunctionData({ abi: TRIGGER_MANAGER_ABI, functionName: "totalTriggers" }),
  );

  if (!totalRaw || totalRaw.length === 0) {
    runtime.log("TriggerManager returned no data — contract may not be deployed at this address.");
    return "No data from TriggerManager.";
  }

  const total = decodeFunctionResult({
    abi: TRIGGER_MANAGER_ABI,
    functionName: "totalTriggers",
    data: toHex(totalRaw),
  });

  runtime.log(`Checking ${total} registered pools...`);

  let activatedCount = 0;

  for (let i = 0n; i < total; i++) {
    // Mirrors checkUpkeep: read per-pool trigger config
    const triggerRaw = contractCall(
      evmClient,
      runtime,
      triggerManagerAddress,
      encodeFunctionData({
        abi: TRIGGER_MANAGER_ABI,
        functionName: "triggers",
        args: [i],
      }),
    );

    const triggerData = decodeFunctionResult({
      abi: TRIGGER_MANAGER_ABI,
      functionName: "triggers",
      data: toHex(triggerRaw),
    });

    const pool = triggerData[0] as Address;
    const triggerType = triggerData[1] as number;
    const source = triggerData[2] as Address;
    const threshold = triggerData[3] as bigint;
    const triggered = triggerData[4] as boolean;

    if (triggered) continue;

    // Mirrors _evaluate: check condition off-chain
    let conditionMet = false;
    if (triggerType === 0) {
      conditionMet = evaluatePriceBelow(evmClient, runtime, source, threshold);
    } else if (triggerType === 1) {
      conditionMet = evaluateValueBelow(evmClient, runtime, source, threshold);
    }

    if (!conditionMet) continue;

    // Mirrors performUpkeep: encode pool address and submit transaction
    const performData = encodeAbiParameters([{ type: "address" }], [pool]);
    const calldata = encodeFunctionData({
      abi: TRIGGER_MANAGER_ABI,
      functionName: "performUpkeep",
      args: [performData],
    });

    const report = runtime.report(prepareReportRequest(calldata)).result();
    evmClient.writeReport(runtime, {
      receiver: triggerManagerAddress,
      report,
      gasConfig: { gasLimit: "500000" },
    }).result();

    runtime.log(`Trigger activated for pool: ${pool}`);
    activatedCount++;
  }

  return `Checked ${total} pools, activated ${activatedCount} trigger(s).`;
};

export const initWorkflow = (config: Config) => {
  const cron = new CronCapability();

  return [handler(cron.trigger({ schedule: config.schedule }), onCronTrigger)];
};

export async function main() {
  const runner = await Runner.newRunner<Config>();
  await runner.run(initWorkflow);
}
