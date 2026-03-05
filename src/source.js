const response = await Functions.makeHttpRequest({
  url: "https://api.llama.fi/protocol/aave"
});

if (!response.data || !response.data.tvl) {
  throw Error("Invalid API response");
}

return Functions.encodeUint256(response.data.tvl);
