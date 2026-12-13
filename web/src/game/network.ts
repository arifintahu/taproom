// Which chain the app is on. Mainnet stakes are real GNOT, so the UI says so and offers no faucet.

export const MAINNET_ID = 'gnoland-1'

export const isMainnet = (network: string) => network === MAINNET_ID
