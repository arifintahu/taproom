# Contract reference

What the Taproom realm does, call by call. The code is the source of truth (`realm/taproom/`); this page is a reading guide for reviewers and for anyone writing a client. Rules that move money are also covered by the Gno tests in the same folder.

Every package path is versioned. The live realm is `gno.land/r/g1vxsg6ht4nklaud70yaszcgkhc9ttancr9nlzzq/taproom/v2` on Gno.land mainnet and on the Onyx testnet (mainnet imports `commitreveal/v2`, Onyx `commitreveal/v0`); `v0` and `v1` stay live on Onyx with their old rounds. Changes to a deployed package ship under a new version path ([SECURITY.md](../SECURITY.md) lists what each version fixed).

## Constants

| Name | Value | Meaning |
|---|---|---|
| Entry fee | 1,000,000 ugnot (1 GNOT) | The only amount `Join` accepts |
| Protocol fee | 50 basis points (0.5%) | Taken from the pot of a completed round only |
| Target | 2/3 of the average | Stored per round as `num`/`den` (2 and 3) |
| Players per round | 10 | `Join` fails when full |
| Open rounds per creator | 3 | Freed when a round is settled |
| Window length | 60 s to 86,400 s | Each of the commit and reveal windows |
| Salt length | 16 to 128 visible ASCII characters | Short salts could be guessed from the hash (there are only 101 picks) |
| Pick | integer 0 to 100 | |

## A round, step by step

1. **Open.** Anyone calls `NewRound`. The creator picks the two window lengths and a board skin.
2. **Seal.** While `t < commitEnd`, each player calls `Join` with exactly 1 GNOT and a commit hash. One seat per address.
3. **Reveal.** While `commitEnd <= t < revealEnd`, each player calls `Reveal` with the pick and salt. The realm recomputes the hash and checks it against the commit.
4. **Settle.** Once `t >= revealEnd`, anyone calls `Settle`. It runs once per round.
5. **Claim.** Winners (or everyone, after a void round) call `Claim` to pull their balance.

The three windows never overlap, so nobody can join or reveal after a round has been settled. All times are block times in Unix seconds.

### The commit

`commit = hex(sha256("<round>:<address>:<pick>:<salt>"))`, computed off chain. `CommitHash(roundID, player, pick, salt)` returns the same value for clients that want to check themselves. Binding the round and the player's address means a copied commit cannot be revealed by anyone else and cannot be reused in another round. `Join` rejects a commit that is not 64 lowercase hex characters.

### Settle

Let `n` be the number of revealed picks and `sum` their total.

- **Fewer than 2 reveals: void.** Every seat is refunded its 1 GNOT, including seats that never revealed. No fee, no points.
- **Otherwise: completed.** The distance of a pick is `|den * n * pick - num * sum|` (integer arithmetic, no division). The smallest distance wins; equal distances split the prize.
  - `fee = pot * 50 / 10000` (rounded down), added to the fee balance.
  - `prize = pot - fee`, split equally between winners; the remainder goes to the first winner in join order.
  - Seats that did not reveal forfeit their 1 GNOT into the pot.
  - Every revealer earns 10 points plus the streak bonus recorded at their reveal; each winner earns 20 more.

Payouts are credited to a per-address balance. Nothing is sent until the owner of the balance calls `Claim`.

## Calls that change state

Every write is a direct wallet call: the realm checks `IsUserCall()`, which is false for other realms and for `maketx run` scripts. Only `Join` takes coins; every other call rejects attached coins. `Settle` is the one exception to the direct-call rule: it reads no caller and pays the same whoever calls it, so a keeper script or another realm may settle rounds.

| Call | Who | Coins | What it does |
|---|---|---|---|
| `NewRound(commitSecs, revealSecs, boardSkin int) int` | any wallet | none | Opens a round and returns its ID. The creator must own `boardSkin` (0, Oak, is free) and have fewer than 3 open rounds |
| `Join(roundID int, commit string)` | any wallet | exactly 1,000,000 ugnot | Takes a seat with a sealed pick during the commit window. Fails when already seated, when the round is full, or when the amount or denomination is wrong |
| `Reveal(roundID int, pick int64, salt string)` | a seated wallet | none | Opens the pick during the reveal window. Moves the weekly streak and stores the bonus on the seat |
| `Settle(roundID int)` | anyone | none | Settles a round after the reveal window (see above) |
| `Claim()` | any wallet | none | Sends the caller's whole balance; the balance is zeroed before the transfer. Fails when it is 0 |
| `WithdrawFees()` | the fee recipient only | none | Sends the accrued protocol fees. The recipient is the deploying address, set once and never changed |
| `BuyFreeze()` | any wallet | none | Spends 40 points on a streak freeze (at most 2 held) |
| `BuySkin(skin int)` | any wallet | none | Spends points on a board skin: Moonlit 150, Gold-trim 400 |
| `BuyItem(itemID int)` | any wallet | none | Spends points on a cosmetic item |
| `Equip(slot int, itemID int)` | any wallet | none | Wears an owned item in its slot (0 hat, 1 outfit, 2 held, 3 companion); `itemID` 0 takes it off |

## Read-only calls

| Call | Returns |
|---|---|
| `RoundCount() int` | Number of rounds opened so far |
| `RoundJSON(id int) string` | One round as JSON: windows, pot, fee, winners, and every seat with its commit and, once revealed, its pick and salt |
| `RoundsJSON(offset, limit int) string` | A page of rounds (at most 100) |
| `PlayerJSON(a address) string` | Points, spent, streak (as the next reveal would see it), freezes, owned and equipped items, skins, claimable balance |
| `LeaderboardJSON(board string, limit int) string` | Top rows (at most 50) of `points`, `net`, `sharp`, `streak` or `style`; each row carries every stat |
| `Claimable(a address) int64` | The address's unclaimed balance in ugnot |
| `PlayerStats(a address)` | Lifetime points, spendable points, streak, freezes |
| `OwnsSkin(a address, skin int) bool` | Whether the address may open a table with that skin |
| `FeeRecipient() address`, `FeesAccrued() int64` | Where fees go and how much is waiting |
| `CommitHash(roundID, player, pick, salt)` | The commit value for a pick |
| `AvatarSVG(a address) string` | The player's gnome as SVG |
| `Render(path string) string` | gnoweb pages: `""` (home), `board/<name>`, `round/<id>`, `player/<address>`. Pages carry call links for what can be done now |

Reveals publish the salt in `RoundJSON`, so any observer can recompute every commit; `tools/verify/verify-round.mjs` does this and re-derives the winners, the fee and the payouts without sharing code with the realm.

## Points, streaks and cosmetics

Points never affect outcomes and cannot be transferred. They are paid at `Settle`, on completed rounds only.

- **Streak.** The week is a Monday 00:00 UTC window. Each play earns a bonus of `min(4 * streak weeks, 20)`. A play in the week after the last one adds a week; a missed week is covered by a freeze, and if there are fewer freezes than missed weeks the streak resets to 1 and every held freeze is used up. A freeze bought today cannot cover a week that is already missed.
- **Ranks.** By lifetime points: Newcomer 0, Regular 100, Sharp 500, Oracle 1,500, Legend 4,000.
- **Items.** 48 items, 12 per slot. An item ID is `slotBase + n` with slot bases 100 (hat), 200 (outfit), 300 (held), 400 (companion) and `n` from 1 to 12. Price by `n`: 1, 5 and 6 cost 40 points (common); 2, 7 and 8 cost 150 (rare); 3, 9 and 10 cost 400 (epic); 4, 11 and 12 cost 1,000 (legendary).
- **Skins.** Three board skins: Oak (free), Moonlit (150), Gold-trim (400). A creator needs the skin to open a table with it.

## Invariants the tests check

- Credits plus the fee equal the pot on a completed round; a void round refunds exactly what was paid and takes no fee.
- The realm balance covers every claimable balance plus the accrued fees. The only inflow is `Join` (exactly 1 GNOT in `ugnot`); the only outflows are `Claim` and `WithdrawFees`, and both zero the balance before sending.
- Lifetime points never decrease; freezes stay between 0 and 2.
- No call or view loops over all players or all rounds: a round has at most 10 seats, each leaderboard keeps its top 50 rows, and a Render page shows at most 10 gnomes.

## Packages the realm is built on

| Package | What it offers |
|---|---|
| `commitreveal/v2` | `New(now, commitSecs, revealSecs) *Session` with `Commit`, `Reveal`, `Phase`, `Has`, `Count`, `IsRevealed`, `Value`, `Players`, `Revealed`, `Unrevealed`, plus `Hash` and `Verify`. No coins and no global state; the importing realm stores the session |
| `avatar/v0` | `Render(addr, equipped [4]int)` (SVG), `DataURI` (base64 image), `Combo` (the address-derived base look) and `ValidItem` |
| `sealedpoll/v0` (a realm) | `NewPoll`, `Vote`, `Open`, `PollCount`, `Tally`, `Render`: sealed polls on `commitreveal`, with no coins |
