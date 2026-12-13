// Which chain the app talks to. Default: MockChain. `?chain=local` uses a local gnodev chain
// (realm/scripts/local-start.sh), signed by a throwaway dev key, or by Adena with `&signer=adena`.
// `?chain=onyx` uses the public Onyx testnet and `?chain=mainnet` Gno.land mainnet (real GNOT); both always sign with Adena.

import './gno/polyfill' // must load before the Gno client modules
import { GnoChain } from './gno/GnoChain'
import { AdenaSigner, DevKeySigner } from './gno/signers'

const REALM = 'gno.land/r/g1vxsg6ht4nklaud70yaszcgkhc9ttancr9nlzzq/taproom/v2'

export const LOCAL = {
  rpc: 'http://127.0.0.1:26657',
  network: 'dev',
  networkLabel: 'Local gnodev',
  realmPath: REALM,
}

export const ONYX = {
  rpc: 'https://rpc.onyx.testnets.gno.land:443',
  network: 'onyx-1',
  networkLabel: 'Testnet onyx-1',
  realmPath: REALM,
}

export const MAINNET = {
  rpc: 'https://rpc.gno.land:443',
  network: 'gnoland-1',
  networkLabel: 'Gno.land mainnet',
  realmPath: REALM,
}

export function chainFromUrl(chain: string, q: URLSearchParams): GnoChain | null {
  if (chain === 'onyx' || chain === 'mainnet') {
    const net = chain === 'mainnet' ? MAINNET : ONYX
    const signer = new AdenaSigner({ chainId: net.network, chainName: net.networkLabel, rpcUrl: net.rpc })
    return new GnoChain({ ...net, signer })
  }
  if (chain !== 'local') return null
  const signer = q.get('signer') === 'adena'
    ? new AdenaSigner({ chainId: LOCAL.network, chainName: LOCAL.networkLabel, rpcUrl: LOCAL.rpc })
    : new DevKeySigner(LOCAL.rpc)
  return new GnoChain({ ...LOCAL, signer })
}
