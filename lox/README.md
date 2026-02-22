# Nexlok

**On-chain time-locked vault protocol for conditional STX custody on Stacks.**

Nexlok lets any principal forge a sovereign vault — a smart contract escrow that
holds STX until a designated block height passes, then releases funds exclusively
to a pre-authorized beneficiary. Vaults are non-custodial, guardian-aware, and
composable with downstream DeFi tooling.

---

## Why Nexlok

Trustless time-locking on Stacks has historically required custom one-off contracts
or reliance on centralized multisigs. Nexlok standardizes the pattern: deposit once,
configure once, claim permissionlessly at maturity. No oracles. No off-chain
coordination. No privileged admin keys after deployment.

Use cases include scheduled inheritance, employee token vesting, conditional escrow,
and timed treasury disbursements.

---

## Core Concepts

**Vault** — The fundamental unit. Each vault has a depositor, a beneficiary, an
optional guardian, a STX balance, and an unlock height. Vaults are identified by
an auto-incrementing `vault-id`.

**Depositor** — Creates the vault and funds it. May retract an unexpired vault
(returning principal) or extend the lock duration. Cannot access funds after the
unlock height.

**Beneficiary** — The sole address authorized to claim a matured vault. Designated
at forge time and immutable thereafter.

**Guardian** — An optional third-party co-signer (e.g. legal trustee, DAO multisig)
that can place a temporary veto on disbursement. Useful for dispute resolution
windows or regulatory holds.

---

## Protocol Parameters

| Parameter             | Value          | Notes               |
|-----------------------|----------------|---------------------|
| Minimum lock duration | 144 blocks     | ~1 day              |
| Maximum lock duration | 52,560 blocks  | ~1 year             |
| Protocol fee          | 0.25% (25 bps) | Collected at forge  |
| Max vaults/depositor  | 20             | Index size limit    |

---

## Public Interface
```clarity
;; Create a vault
(forge-vault beneficiary guardian lock-duration memo deposit-amount)

;; Beneficiary claims a matured vault
(claim-vault vault-id)

;; Depositor retracts an unexpired vault
(retract-vault vault-id)

;; Guardian places a temporary disbursement veto
(invoke-guardian-veto vault-id veto-duration)

;; Guardian lifts their active veto
(lift-guardian-veto vault-id)

;; Depositor extends the lock duration
(extend-vault-lock vault-id extra-blocks)
```

---

## Read-Only Queries
```clarity
(get-vault vault-id)                  ;; full vault record
(get-vault-status vault-id)           ;; lock state, blocks remaining, balance
(get-depositor-vaults depositor)      ;; list of vault-ids for a depositor
(get-protocol-stats)                  ;; aggregate protocol metrics
(estimate-net-deposit gross-amount)   ;; fee breakdown before forging
```

---

## Security Model

Nexlok follows the Checks-Effects-Interactions (CEI) pattern throughout. Vault
state is marked dissolved before any outbound STX transfer, eliminating reentrancy
risk. The contract owner can pause the protocol globally in an emergency but cannot
redirect or confiscate vault balances. Fee parameters are hardcoded at deployment —
no admin can modify them post-launch.

---

## Development
```bash
# Clone
git clone https://github.com/randy830/Nexlox.git
cd nexlok

# Install Clarinet
curl -sL https://install.clarinet.network | sh

# Run tests
clarinet test

# Check contract
clarinet check contracts/nexlok.clar

# Deploy to testnet
clarinet deployments apply --testnet
```

What's included:
  nexlok.clar         — Main vault contract with forge, claim, retract,
                        guardian veto, and lock extension flows
  nexlok-traits.clar  — Guardian trait interface for downstream composability
  README.md           — Protocol overview, parameter reference, dev guide

Design decisions:
  Vault state is finalized (marked dissolved) before any STX transfer to enforce
  CEI ordering. Guardian veto expiry is tracked in guardian-assignments
  independently of the vault record, keeping the core map lean. The depositor
  vault index is capped at 20 entries per principal to prevent unbounded list
  growth on-chain. Protocol fee (25 bps) is collected at forge time in a single
  transfer to the treasury rather than on claim, reducing surface area during
  the claim path.