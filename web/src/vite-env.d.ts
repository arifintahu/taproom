/// <reference types="vite/client" />

interface ImportMetaEnv {
  /** Chain used when the URL names none: "onyx" or "mainnet" on the hosted site; unset means the mock chain. */
  readonly VITE_DEFAULT_CHAIN?: string
}
