import { describe, expect, it } from 'vitest'
import { MAINNET, ONYX } from '../chain/config'
import { isMainnet, MAINNET_ID } from './network'

describe('network', () => {
  it('only gnoland-1 is mainnet', () => {
    expect(isMainnet('gnoland-1')).toBe(true)
    expect(isMainnet('onyx-1')).toBe(false)
    expect(isMainnet('dev')).toBe(false)
  })

  it('the mainnet config points at the mainnet node and the same realm as the testnet', () => {
    expect(MAINNET.network).toBe(MAINNET_ID)
    expect(MAINNET.rpc).toBe('https://rpc.gno.land:443')
    expect(MAINNET.realmPath).toBe(ONYX.realmPath)
    expect(MAINNET.networkLabel).toBe('Gno.land mainnet')
  })
})
