;; title: nexlok
;; version: 1.0.0
;; summary: On-chain time-locked vault protocol for conditional STX custody
;; description: Nexlok enables users to deposit STX into sovereign vaults with
;;   configurable lock durations, beneficiary designations, and optional guardian
;;   override authority. Designed for trustless inheritance, scheduled disbursements,
;;   and conditional escrow arrangements on the Stacks blockchain.

;; token definitions
;; (no fungible token - protocol operates on native STX)

;; constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED        (err u100))
(define-constant ERR-VAULT-NOT-FOUND       (err u101))
(define-constant ERR-VAULT-STILL-LOCKED    (err u102))
(define-constant ERR-VAULT-ALREADY-EXISTS  (err u103))
(define-constant ERR-INVALID-DURATION      (err u104))
(define-constant ERR-INVALID-AMOUNT        (err u105))
(define-constant ERR-BENEFICIARY-MISMATCH  (err u106))
(define-constant ERR-GUARDIAN-VETO-ACTIVE  (err u107))
(define-constant ERR-TRANSFER-FAILED       (err u108))

(define-constant MIN-LOCK-DURATION   u144)
(define-constant MAX-LOCK-DURATION   u52560)
(define-constant PROTOCOL-FEE-BPS    u25)
(define-constant BPS-DENOMINATOR     u10000)

;; data vars
(define-data-var nexlok-vault-nonce   uint u0)
(define-data-var protocol-treasury    principal CONTRACT-OWNER)
(define-data-var protocol-paused      bool false)
(define-data-var total-stx-custodied  uint u0)

;; data maps
(define-map nexlok-vaults
  { vault-id: uint }
  {
    depositor:         principal,
    beneficiary:       principal,
    guardian:          (optional principal),
    stx-balance:       uint,
    unlock-height:     uint,
    creation-height:   uint,
    guardian-veto:     bool,
    is-dissolved:      bool,
    memo:              (string-utf8 128)
  }
)

(define-map depositor-vault-index
  { depositor: principal }
  { vault-ids: (list 20 uint) }
)

(define-map guardian-assignments
  { guardian: principal, vault-id: uint }
  { assigned-at: uint, veto-expires: uint }
)

;; ---------------------------------------------------------------
;; public functions
;; ---------------------------------------------------------------

(define-public (forge-vault
    (beneficiary principal)
    (guardian (optional principal))
    (lock-duration uint)
    (memo (string-utf8 128))
    (deposit-amount uint))
  (let (
    (vault-id      (+ (var-get nexlok-vault-nonce) u1))
    (unlock-height (+ block-height lock-duration))
    (protocol-fee  (/ (* deposit-amount PROTOCOL-FEE-BPS) BPS-DENOMINATOR))
    (net-deposit   (- deposit-amount protocol-fee))
    (treasury      (var-get protocol-treasury))
  )
    (asserts! (not (var-get protocol-paused))      ERR-NOT-AUTHORIZED)
    (asserts! (>= lock-duration MIN-LOCK-DURATION) ERR-INVALID-DURATION)
    (asserts! (<= lock-duration MAX-LOCK-DURATION) ERR-INVALID-DURATION)
    (asserts! (> deposit-amount u0)                ERR-INVALID-AMOUNT)

    (try! (stx-transfer? net-deposit tx-sender (as-contract tx-sender)))
    (try! (stx-transfer? protocol-fee tx-sender treasury))

    (map-set nexlok-vaults
      { vault-id: vault-id }
      {
        depositor:       tx-sender,
        beneficiary:     beneficiary,
        guardian:        guardian,
        stx-balance:     net-deposit,
        unlock-height:   unlock-height,
        creation-height: block-height,
        guardian-veto:   false,
        is-dissolved:    false,
        memo:            memo
      }
    )

    (let ((current-index (default-to { vault-ids: (list) }
                           (map-get? depositor-vault-index { depositor: tx-sender }))))
      (map-set depositor-vault-index
        { depositor: tx-sender }
        { vault-ids: (unwrap-panic (as-max-len?
            (append (get vault-ids current-index) vault-id) u20)) }
      )
    )

    (var-set nexlok-vault-nonce vault-id)
    (var-set total-stx-custodied (+ (var-get total-stx-custodied) net-deposit))
    (ok vault-id)
  )
)

(define-public (claim-vault (vault-id uint))
  (let (
    (vault   (unwrap! (map-get? nexlok-vaults { vault-id: vault-id }) ERR-VAULT-NOT-FOUND))
    (balance (get stx-balance vault))
  )
    (asserts! (is-eq tx-sender (get beneficiary vault))   ERR-BENEFICIARY-MISMATCH)
    (asserts! (not (get is-dissolved vault))              ERR-VAULT-NOT-FOUND)
    (asserts! (>= block-height (get unlock-height vault)) ERR-VAULT-STILL-LOCKED)
    (asserts! (not (get guardian-veto vault))             ERR-GUARDIAN-VETO-ACTIVE)

    (map-set nexlok-vaults { vault-id: vault-id }
      (merge vault { is-dissolved: true, stx-balance: u0 }))

    (var-set total-stx-custodied (- (var-get total-stx-custodied) balance))
    (try! (as-contract (stx-transfer? balance tx-sender (get beneficiary vault))))
    (ok balance)
  )
)

(define-public (retract-vault (vault-id uint))
  (let (
    (vault   (unwrap! (map-get? nexlok-vaults { vault-id: vault-id }) ERR-VAULT-NOT-FOUND))
    (balance (get stx-balance vault))
  )
    (asserts! (is-eq tx-sender (get depositor vault))    ERR-NOT-AUTHORIZED)
    (asserts! (not (get is-dissolved vault))             ERR-VAULT-NOT-FOUND)
    (asserts! (< block-height (get unlock-height vault)) ERR-VAULT-STILL-LOCKED)

    (map-set nexlok-vaults { vault-id: vault-id }
      (merge vault { is-dissolved: true, stx-balance: u0 }))

    (var-set total-stx-custodied (- (var-get total-stx-custodied) balance))
    (try! (as-contract (stx-transfer? balance tx-sender (get depositor vault))))
    (ok balance)
  )
)

(define-public (invoke-guardian-veto (vault-id uint) (veto-duration uint))
  (let (
    (vault (unwrap! (map-get? nexlok-vaults { vault-id: vault-id }) ERR-VAULT-NOT-FOUND))
  )
    (asserts! (is-eq (some tx-sender) (get guardian vault)) ERR-NOT-AUTHORIZED)
    (asserts! (not (get is-dissolved vault))                ERR-VAULT-NOT-FOUND)

    (map-set nexlok-vaults { vault-id: vault-id }
      (merge vault { guardian-veto: true }))

    (map-set guardian-assignments
      { guardian: tx-sender, vault-id: vault-id }
      { assigned-at: block-height, veto-expires: (+ block-height veto-duration) })

    (ok true)
  )
)

(define-public (lift-guardian-veto (vault-id uint))
  (let (
    (vault (unwrap! (map-get? nexlok-vaults { vault-id: vault-id }) ERR-VAULT-NOT-FOUND))
  )
    (asserts! (is-eq (some tx-sender) (get guardian vault)) ERR-NOT-AUTHORIZED)

    (map-set nexlok-vaults { vault-id: vault-id }
      (merge vault { guardian-veto: false }))

    (ok true)
  )
)

(define-public (extend-vault-lock (vault-id uint) (extra-blocks uint))
  (let (
    (vault      (unwrap! (map-get? nexlok-vaults { vault-id: vault-id }) ERR-VAULT-NOT-FOUND))
    (new-unlock (+ (get unlock-height vault) extra-blocks))
  )
    (asserts! (is-eq tx-sender (get depositor vault))    ERR-NOT-AUTHORIZED)
    (asserts! (not (get is-dissolved vault))             ERR-VAULT-NOT-FOUND)
    (asserts! (< block-height (get unlock-height vault)) ERR-VAULT-STILL-LOCKED)

    (map-set nexlok-vaults { vault-id: vault-id }
      (merge vault { unlock-height: new-unlock }))

    (ok new-unlock)
  )
)

(define-public (set-protocol-paused (paused bool))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (var-set protocol-paused paused)
    (ok paused)
  )
)

(define-public (set-protocol-treasury (new-treasury principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (var-set protocol-treasury new-treasury)
    (ok new-treasury)
  )
)

;; ---------------------------------------------------------------
;; read only functions
;; ---------------------------------------------------------------

(define-read-only (get-vault (vault-id uint))
  (map-get? nexlok-vaults { vault-id: vault-id })
)

(define-read-only (get-vault-status (vault-id uint))
  (match (map-get? nexlok-vaults { vault-id: vault-id })
    vault (ok {
      locked:           (< block-height (get unlock-height vault)),
      blocks-remaining: (if (< block-height (get unlock-height vault))
                          (- (get unlock-height vault) block-height)
                          u0),
      dissolved:        (get is-dissolved vault),
      veto-active:      (get guardian-veto vault),
      balance:          (get stx-balance vault)
    })
    ERR-VAULT-NOT-FOUND
  )
)

(define-read-only (get-depositor-vaults (depositor principal))
  (default-to { vault-ids: (list) }
    (map-get? depositor-vault-index { depositor: depositor }))
)

(define-read-only (get-protocol-stats)
  {
    total-vaults-created: (var-get nexlok-vault-nonce),
    total-stx-custodied:  (var-get total-stx-custodied),
    protocol-paused:      (var-get protocol-paused),
    treasury:             (var-get protocol-treasury)
  }
)

(define-read-only (estimate-net-deposit (gross-amount uint))
  (let ((fee (/ (* gross-amount PROTOCOL-FEE-BPS) BPS-DENOMINATOR)))
    { gross: gross-amount, fee: fee, net: (- gross-amount fee) }
  )
)

;; ---------------------------------------------------------------
;; private functions
;; ---------------------------------------------------------------

(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (vault-is-claimable (vault-id uint))
  (match (map-get? nexlok-vaults { vault-id: vault-id })
    vault (and
      (not (get is-dissolved vault))
      (not (get guardian-veto vault))
      (>= block-height (get unlock-height vault)))
    false
  )
)