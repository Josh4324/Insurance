import { describe, expect } from "bun:test";
import { EVMClient } from "@chainlink/cre-sdk";
import {
  addContractMock,
  EvmMock,
  ConsensusMock,
  newTestRuntime,
  test,
} from "@chainlink/cre-sdk/test";
import { onCronTrigger, initWorkflow, type Config } from "./main";
import { getAddress } from "viem";

// ─── Test addresses (getAddress ensures EIP-55 checksum) ─────────────────────

const CHAIN_SELECTOR = EVMClient.SUPPORTED_CHAIN_SELECTORS["ethereum-testnet-sepolia"];
const TRIGGER_MANAGER = getAddress("0x1000000000000000000000000000000000000001");
const AGGREGATOR      = getAddress("0x2000000000000000000000000000000000000002");
const VALUE_PROVIDER  = getAddress("0x3000000000000000000000000000000000000003");
const CALLER          = getAddress("0x0000000000000000000000000000000000000000");
const POOL_A          = getAddress("0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa");
const POOL_B          = getAddress("0xbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb");

// ─── ABIs (mirror main.ts) ───────────────────────────────────────────────────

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

// ─── Shared helpers ──────────────────────────────────────────────────────────

const TEST_CONFIG: Config = {
  schedule: "*/5 * * * *",
  triggerManagerAddress: TRIGGER_MANAGER,
  chainSelectorName: "ethereum-testnet-sepolia",
  callerAddress: CALLER,
};

const NOW_MS = 1_700_000_000_000; // fixed "now" for deterministic time tests
const RECENT_UPDATED_AT = BigInt(Math.floor((NOW_MS - 30 * 60 * 1000) / 1000)); // 30 min ago
const STALE_UPDATED_AT = BigInt(Math.floor((NOW_MS - 2 * 3600 * 1000) / 1000)); // 2 hours ago

function setupRuntime() {
  const runtime = newTestRuntime();
  runtime.config = TEST_CONFIG;
  runtime.setTimeProvider(() => NOW_MS);
  return runtime;
}

function setupMocks() {
  const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
  const consensusMock = ConsensusMock.testInstance();

  consensusMock.report = () => ({
    configDigest: "",
    seqNr: "0",
    reportContext: "",
    rawReport: "",
    sigs: [],
  });

  const triggerManagerMock = addContractMock(evmMock, {
    address: TRIGGER_MANAGER,
    abi: TRIGGER_MANAGER_ABI,
  });

  const aggregatorMock = addContractMock(evmMock, {
    address: AGGREGATOR,
    abi: AGGREGATOR_ABI,
  });

  const valueProviderMock = addContractMock(evmMock, {
    address: VALUE_PROVIDER,
    abi: VALUE_PROVIDER_ABI,
  });

  return { triggerManagerMock, aggregatorMock, valueProviderMock };
}

// ─── initWorkflow ─────────────────────────────────────────────────────────────

describe("initWorkflow", () => {
  test("returns one handler with the configured cron schedule", () => {
    const config: Config = { ...TEST_CONFIG, schedule: "0 0 * * *" };
    const handlers = initWorkflow(config);

    expect(handlers).toBeArray();
    expect(handlers).toHaveLength(1);
    expect(handlers[0].trigger.config.schedule).toBe("0 0 * * *");
  });

  test("handler delegates to onCronTrigger", () => {
    const { triggerManagerMock } = setupMocks();
    triggerManagerMock.totalTriggers = () => 0n;

    const runtime = setupRuntime();
    const handlers = initWorkflow(TEST_CONFIG);

    const result = handlers[0].fn(runtime, {});
    expect(result).toBe(onCronTrigger(runtime));
  });
});

// ─── onCronTrigger ────────────────────────────────────────────────────────────

describe("onCronTrigger", () => {
  test("returns summary with 0 pools when no triggers are registered", () => {
    const { triggerManagerMock } = setupMocks();
    triggerManagerMock.totalTriggers = () => 0n;

    const runtime = setupRuntime();
    const result = onCronTrigger(runtime);

    expect(result).toBe("Checked 0 pools, activated 0 trigger(s).");
  });

  test("logs the total pool count at startup", () => {
    const { triggerManagerMock } = setupMocks();
    triggerManagerMock.totalTriggers = () => 3n;
    triggerManagerMock.triggers = () => [POOL_A, 0, AGGREGATOR, 1000n, true, 0n];

    const runtime = setupRuntime();
    onCronTrigger(runtime);

    expect(runtime.getLogs()).toContain("Checking 3 registered pools...");
  });

  test("skips pools that are already triggered", () => {
    const { triggerManagerMock } = setupMocks();
    triggerManagerMock.totalTriggers = () => 1n;
    triggerManagerMock.triggers = () => [POOL_A, 0, AGGREGATOR, 1000n, true, 0n];

    const runtime = setupRuntime();
    const result = onCronTrigger(runtime);

    expect(result).toBe("Checked 1 pools, activated 0 trigger(s).");
  });

  describe("PRICE_BELOW (triggerType = 0)", () => {
    test("activates trigger and calls performUpkeep when price is below threshold", () => {
      const { triggerManagerMock, aggregatorMock } = setupMocks();

      triggerManagerMock.totalTriggers = () => 1n;
      triggerManagerMock.triggers = () => [POOL_A, 0, AGGREGATOR, 1000n, false, 0n];
      // price (500) < threshold (1000) → should trigger
      aggregatorMock.latestRoundData = () => [1n, 500n, 0n, RECENT_UPDATED_AT, 1n];

      let writeReportReceiver: Uint8Array | undefined;
      triggerManagerMock.writeReport = (input) => {
        writeReportReceiver = input.receiver;
        return { txStatus: "TX_STATUS_SUCCESS" };
      };

      const runtime = setupRuntime();
      const result = onCronTrigger(runtime);

      expect(result).toBe("Checked 1 pools, activated 1 trigger(s).");
      expect(writeReportReceiver).toBeDefined();
      expect(runtime.getLogs()).toContain(`Trigger activated for pool: ${POOL_A}`);
    });

    test("does not activate when price is at or above threshold", () => {
      const { triggerManagerMock, aggregatorMock } = setupMocks();

      triggerManagerMock.totalTriggers = () => 1n;
      triggerManagerMock.triggers = () => [POOL_A, 0, AGGREGATOR, 1000n, false, 0n];
      // price (1000) >= threshold (1000) → should NOT trigger
      aggregatorMock.latestRoundData = () => [1n, 1000n, 0n, RECENT_UPDATED_AT, 1n];

      const runtime = setupRuntime();
      const result = onCronTrigger(runtime);

      expect(result).toBe("Checked 1 pools, activated 0 trigger(s).");
    });

    test("does not activate when price is zero or negative", () => {
      const { triggerManagerMock, aggregatorMock } = setupMocks();

      triggerManagerMock.totalTriggers = () => 1n;
      triggerManagerMock.triggers = () => [POOL_A, 0, AGGREGATOR, 1000n, false, 0n];
      aggregatorMock.latestRoundData = () => [1n, 0n, 0n, RECENT_UPDATED_AT, 1n];

      const runtime = setupRuntime();
      const result = onCronTrigger(runtime);

      expect(result).toBe("Checked 1 pools, activated 0 trigger(s).");
    });

    test("does not activate when price data is stale (> 1 hour old)", () => {
      const { triggerManagerMock, aggregatorMock } = setupMocks();

      triggerManagerMock.totalTriggers = () => 1n;
      triggerManagerMock.triggers = () => [POOL_A, 0, AGGREGATOR, 1000n, false, 0n];
      // price (500) < threshold (1000) but updatedAt is 2 hours ago
      aggregatorMock.latestRoundData = () => [1n, 500n, 0n, STALE_UPDATED_AT, 1n];

      const runtime = setupRuntime();
      const result = onCronTrigger(runtime);

      expect(result).toBe("Checked 1 pools, activated 0 trigger(s).");
    });

    test("does not activate when answeredInRound < roundId (invalid round)", () => {
      const { triggerManagerMock, aggregatorMock } = setupMocks();

      triggerManagerMock.totalTriggers = () => 1n;
      triggerManagerMock.triggers = () => [POOL_A, 0, AGGREGATOR, 1000n, false, 0n];
      // answeredInRound (0) < roundId (5) → invalid round
      aggregatorMock.latestRoundData = () => [5n, 500n, 0n, RECENT_UPDATED_AT, 0n];

      const runtime = setupRuntime();
      const result = onCronTrigger(runtime);

      expect(result).toBe("Checked 1 pools, activated 0 trigger(s).");
    });
  });

  describe("VALUE_BELOW (triggerType = 1)", () => {
    test("activates trigger when value is below threshold", () => {
      const { triggerManagerMock, valueProviderMock } = setupMocks();

      triggerManagerMock.totalTriggers = () => 1n;
      triggerManagerMock.triggers = () => [POOL_A, 1, VALUE_PROVIDER, 5000n, false, 0n];
      // value (3000) < threshold (5000) → should trigger
      valueProviderMock.getValue = () => 3000n;

      let writeReportCalled = false;
      triggerManagerMock.writeReport = () => {
        writeReportCalled = true;
        return { txStatus: "TX_STATUS_SUCCESS" };
      };

      const runtime = setupRuntime();
      const result = onCronTrigger(runtime);

      expect(result).toBe("Checked 1 pools, activated 1 trigger(s).");
      expect(writeReportCalled).toBe(true);
      expect(runtime.getLogs()).toContain(`Trigger activated for pool: ${POOL_A}`);
    });

    test("does not activate when value is at or above threshold", () => {
      const { triggerManagerMock, valueProviderMock } = setupMocks();

      triggerManagerMock.totalTriggers = () => 1n;
      triggerManagerMock.triggers = () => [POOL_A, 1, VALUE_PROVIDER, 5000n, false, 0n];
      // value (5000) >= threshold (5000) → should NOT trigger
      valueProviderMock.getValue = () => 5000n;

      const runtime = setupRuntime();
      const result = onCronTrigger(runtime);

      expect(result).toBe("Checked 1 pools, activated 0 trigger(s).");
    });
  });

  describe("multiple pools", () => {
    test("activates only eligible pools, skipping triggered and non-meeting ones", () => {
      const POOL_C = getAddress("0xcccccccccccccccccccccccccccccccccccccccc");
      const { triggerManagerMock, aggregatorMock, valueProviderMock } = setupMocks();

      // Pool A: PRICE_BELOW, already triggered → skip
      // Pool B: VALUE_BELOW, condition met → activate
      // Pool C: PRICE_BELOW, price above threshold → no activate
      triggerManagerMock.totalTriggers = () => 3n;
      triggerManagerMock.triggers = (id) => {
        if (id === 0n) return [POOL_A, 0, AGGREGATOR, 1000n, true, 0n];
        if (id === 1n) return [POOL_B, 1, VALUE_PROVIDER, 5000n, false, 0n];
        return [POOL_C, 0, AGGREGATOR, 1000n, false, 0n];
      };

      aggregatorMock.latestRoundData = () => [1n, 1500n, 0n, RECENT_UPDATED_AT, 1n]; // price > threshold
      valueProviderMock.getValue = () => 3000n; // value < threshold

      triggerManagerMock.writeReport = () => ({ txStatus: "TX_STATUS_SUCCESS" });

      const runtime = setupRuntime();
      const result = onCronTrigger(runtime);

      expect(result).toBe("Checked 3 pools, activated 1 trigger(s).");
      const logs = runtime.getLogs();
      expect(logs).toContain(`Trigger activated for pool: ${POOL_B}`);
      expect(logs).not.toContain(`Trigger activated for pool: ${POOL_A}`);
      expect(logs).not.toContain(`Trigger activated for pool: ${POOL_C}`);
    });

    test("activates multiple pools in one run", () => {
      const { triggerManagerMock, aggregatorMock } = setupMocks();

      triggerManagerMock.totalTriggers = () => 2n;
      triggerManagerMock.triggers = (id) => {
        if (id === 0n) return [POOL_A, 0, AGGREGATOR, 1000n, false, 0n];
        return [POOL_B, 0, AGGREGATOR, 1000n, false, 0n];
      };
      aggregatorMock.latestRoundData = () => [1n, 500n, 0n, RECENT_UPDATED_AT, 1n];

      let writeReportCount = 0;
      triggerManagerMock.writeReport = () => {
        writeReportCount++;
        return { txStatus: "TX_STATUS_SUCCESS" };
      };

      const runtime = setupRuntime();
      const result = onCronTrigger(runtime);

      expect(result).toBe("Checked 2 pools, activated 2 trigger(s).");
      expect(writeReportCount).toBe(2);
    });
  });
});
