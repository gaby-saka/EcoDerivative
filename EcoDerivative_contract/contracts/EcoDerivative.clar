;; EcoDerivative
;; Mints tokenized carbon footprint derivatives from product data,
;; building a verifiable and composable environmental ledger on-chain.

;; -------------------------------------------------------------------
;; Constants
;; -------------------------------------------------------------------

(define-constant CONTRACT-OWNER tx-sender)

(define-constant ERR-NOT-OWNER             (err u100))
(define-constant ERR-NOT-AUTHORIZED        (err u101))
(define-constant ERR-PRODUCT-NOT-FOUND     (err u102))
(define-constant ERR-DERIVATIVE-NOT-FOUND  (err u103))
(define-constant ERR-ALREADY-EXISTS        (err u104))
(define-constant ERR-INVALID-AMOUNT        (err u105))
(define-constant ERR-INVALID-PARAMS        (err u106))
(define-constant ERR-INSUFFICIENT-BALANCE  (err u107))
(define-constant ERR-NOT-TRANSFERABLE      (err u108))
(define-constant ERR-ORACLE-NOT-FOUND      (err u109))
(define-constant ERR-ALREADY-RETIRED       (err u110))
(define-constant ERR-NOT-VERIFIED          (err u111))
(define-constant ERR-EXPIRED               (err u112))

;; Derivative status codes
(define-constant STATUS-PENDING    u0)
(define-constant STATUS-VERIFIED   u1)
(define-constant STATUS-ACTIVE     u2)
(define-constant STATUS-RETIRED    u3)
(define-constant STATUS-CANCELLED  u4)

;; Carbon intensity units: micro-grams CO2-equivalent per unit (ug CO2e)
;; Using integer math scaled by 1,000,000 to represent decimals
(define-constant SCALE u1000000)

;; Maximum supply per derivative token series
(define-constant MAX-SUPPLY u1000000000000)

;; Expiry grace period in blocks (~30 days at ~10 min/block)
(define-constant EXPIRY-BLOCKS u4320)

;; -------------------------------------------------------------------
;; Data Maps and Variables
;; -------------------------------------------------------------------

;; Global counters
(define-data-var next-product-id          uint u1)
(define-data-var next-derivative-id       uint u1)
(define-data-var total-co2-retired        uint u0)  ;; lifetime ug CO2e retired
(define-data-var total-derivatives-minted uint u0)

;; Approved oracles / verifiers allowed to attest product data
(define-map approved-oracles
  { oracle: principal }
  { active: bool, name: (string-ascii 64), added-at: uint }
)

;; Product registry -- each product has a carbon footprint record
(define-map products
  { product-id: uint }
  {
    owner:         principal,
    name:          (string-ascii 128),
    description:   (string-ascii 256),
    category:      (string-ascii 64),
    ;; Carbon intensity: ug CO2e per functional unit (scaled by SCALE)
    co2-intensity: uint,
    ;; Functional unit label e.g. "kg", "unit", "kWh"
    unit-label:    (string-ascii 32),
    verified-by:   (optional principal),
    verified-at:   (optional uint),
    status:        uint,
    created-at:    uint,
    metadata-hash: (buff 32)  ;; SHA-256 of off-chain product data
  }
)

;; Track how many products each owner has registered
(define-map owner-product-count
  { owner: principal }
  { count: uint }
)

;; Derivative token series - each series is backed by one product
(define-map derivatives
  { derivative-id: uint }
  {
    product-id:     uint,
    series-name:    (string-ascii 128),
    issuer:         principal,
    ;; ug CO2e represented per token (1 token = this many ug CO2e)
    co2-per-token:  uint,
    total-supply:   uint,
    circulating:    uint,
    retired-supply: uint,
    status:         uint,
    transferable:   bool,
    issued-at:      uint,
    expires-at:     uint,   ;; 0 means no expiry
    series-hash:    (buff 32)
  }
)

;; Token balances: (derivative-id, holder) -> balance
(define-map balances
  { derivative-id: uint, holder: principal }
  { amount: uint }
)

;; Retirement ledger: one entry per (derivative, holder, block)
(define-map retirements
  { derivative-id: uint, holder: principal, retired-at: uint }
  {
    amount:          uint,
    co2-retired:     uint,   ;; ug CO2e retired in this event
    beneficiary:     (string-ascii 128),
    retirement-hash: (buff 32)
  }
)

;; Per-holder total CO2 retired across all derivative series
(define-map holder-co2-retired
  { holder: principal }
  { total-ug-co2e: uint }
)

;; Allowances for delegated transfers
(define-map allowances
  { derivative-id: uint, owner: principal, spender: principal }
  { amount: uint }
)

;; Two-step ownership handoff
(define-data-var pending-owner (optional principal) none)

;; -------------------------------------------------------------------
;; Private Helpers
;; -------------------------------------------------------------------

(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-approved-oracle (who principal))
  (match (map-get? approved-oracles { oracle: who })
    entry (get active entry)
    false
  )
)

(define-private (derivative-exists (derivative-id uint))
  (is-some (map-get? derivatives { derivative-id: derivative-id }))
)

(define-private (get-balance-or-zero (derivative-id uint) (holder principal))
  (default-to u0
    (get amount (map-get? balances { derivative-id: derivative-id, holder: holder }))
  )
)

(define-private (get-allowance-or-zero (derivative-id uint) (owner principal) (spender principal))
  (default-to u0
    (get amount (map-get? allowances { derivative-id: derivative-id, owner: owner, spender: spender }))
  )
)

(define-private (not-expired (expires-at uint))
  (or (is-eq expires-at u0) (>= expires-at stacks-block-height))
)

;; -------------------------------------------------------------------
;; Oracle Management  (contract owner only)
;; -------------------------------------------------------------------

(define-public (add-oracle (oracle principal) (name (string-ascii 64)))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-OWNER)
    (asserts! (> (len name) u0) ERR-INVALID-PARAMS)
    (asserts! (is-none (map-get? approved-oracles { oracle: oracle })) ERR-ALREADY-EXISTS)
    (map-set approved-oracles
      { oracle: oracle }
      { active: true, name: name, added-at: stacks-block-height }
    )
    (ok true)
  )
)

(define-public (deactivate-oracle (oracle principal))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-OWNER)
    (asserts! (is-some (map-get? approved-oracles { oracle: oracle })) ERR-ORACLE-NOT-FOUND)
    (map-set approved-oracles
      { oracle: oracle }
      (merge (unwrap-panic (map-get? approved-oracles { oracle: oracle }))
             { active: false })
    )
    (ok true)
  )
)

(define-public (reactivate-oracle (oracle principal))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-OWNER)
    (asserts! (is-some (map-get? approved-oracles { oracle: oracle })) ERR-ORACLE-NOT-FOUND)
    (map-set approved-oracles
      { oracle: oracle }
      (merge (unwrap-panic (map-get? approved-oracles { oracle: oracle }))
             { active: true })
    )
    (ok true)
  )
)

;; -------------------------------------------------------------------
;; Product Registry
;; -------------------------------------------------------------------

;; Register a new product with its carbon footprint data.
;; Anyone may register; verification requires an approved oracle.
(define-public (register-product
    (name          (string-ascii 128))
    (description   (string-ascii 256))
    (category      (string-ascii 64))
    (co2-intensity uint)
    (unit-label    (string-ascii 32))
    (metadata-hash (buff 32))
  )
  (let (
    (product-id (var-get next-product-id))
  )
    (asserts! (> (len name) u0) ERR-INVALID-PARAMS)
    (asserts! (> co2-intensity u0) ERR-INVALID-PARAMS)
    (asserts! (> (len unit-label) u0) ERR-INVALID-PARAMS)
    (map-set products
      { product-id: product-id }
      {
        owner:         tx-sender,
        name:          name,
        description:   description,
        category:      category,
        co2-intensity: co2-intensity,
        unit-label:    unit-label,
        verified-by:   none,
        verified-at:   none,
        status:        STATUS-PENDING,
        created-at:    stacks-block-height,
        metadata-hash: metadata-hash
      }
    )
    (map-set owner-product-count
      { owner: tx-sender }
      { count: (+ u1 (default-to u0
          (get count (map-get? owner-product-count { owner: tx-sender })))) }
    )
    (var-set next-product-id (+ product-id u1))
    (ok product-id)
  )
)

;; An approved oracle attests to the accuracy of a product's carbon data.
(define-public (verify-product (product-id uint))
  (let (
    (product (unwrap! (map-get? products { product-id: product-id }) ERR-PRODUCT-NOT-FOUND))
  )
    (asserts! (is-approved-oracle tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status product) STATUS-PENDING) ERR-INVALID-PARAMS)
    (map-set products
      { product-id: product-id }
      (merge product {
        verified-by: (some tx-sender),
        verified-at: (some stacks-block-height),
        status:      STATUS-VERIFIED
      })
    )
    (ok true)
  )
)

;; Product owner can update carbon intensity before an oracle has verified it.
(define-public (update-product-co2
    (product-id    uint)
    (co2-intensity uint)
    (metadata-hash (buff 32))
  )
  (let (
    (product (unwrap! (map-get? products { product-id: product-id }) ERR-PRODUCT-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get owner product)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status product) STATUS-PENDING) ERR-INVALID-PARAMS)
    (asserts! (> co2-intensity u0) ERR-INVALID-PARAMS)
    (map-set products
      { product-id: product-id }
      (merge product {
        co2-intensity: co2-intensity,
        metadata-hash: metadata-hash
      })
    )
    (ok true)
  )
)

;; -------------------------------------------------------------------
;; Derivative Issuance
;; -------------------------------------------------------------------

;; Issue a new derivative token series backed by a verified product.
;; Only the product owner may issue derivatives against their product.
(define-public (issue-derivative
    (product-id   uint)
    (series-name  (string-ascii 128))
    (total-supply uint)
    (transferable bool)
    (expires-at   uint)
    (series-hash  (buff 32))
  )
  (let (
    (product       (unwrap! (map-get? products { product-id: product-id }) ERR-PRODUCT-NOT-FOUND))
    (derivative-id (var-get next-derivative-id))
    (co2-per-token (get co2-intensity product))
  )
    (asserts! (is-eq tx-sender (get owner product)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status product) STATUS-VERIFIED) ERR-NOT-VERIFIED)
    (asserts! (> (len series-name) u0) ERR-INVALID-PARAMS)
    (asserts! (> total-supply u0) ERR-INVALID-PARAMS)
    (asserts! (<= total-supply MAX-SUPPLY) ERR-INVALID-PARAMS)
    (asserts!
      (or (is-eq expires-at u0) (> expires-at stacks-block-height))
      ERR-INVALID-PARAMS
    )
    (map-set derivatives
      { derivative-id: derivative-id }
      {
        product-id:     product-id,
        series-name:    series-name,
        issuer:         tx-sender,
        co2-per-token:  co2-per-token,
        total-supply:   total-supply,
        circulating:    total-supply,
        retired-supply: u0,
        status:         STATUS-ACTIVE,
        transferable:   transferable,
        issued-at:      stacks-block-height,
        expires-at:     expires-at,
        series-hash:    series-hash
      }
    )
    ;; Credit full supply to issuer
    (map-set balances
      { derivative-id: derivative-id, holder: tx-sender }
      { amount: total-supply }
    )
    (var-set next-derivative-id (+ derivative-id u1))
    (var-set total-derivatives-minted (+ (var-get total-derivatives-minted) u1))
    (ok derivative-id)
  )
)

;; Issuer cancels a derivative series, freezing all further transfers.
(define-public (cancel-derivative (derivative-id uint))
  (let (
    (deriv (unwrap! (map-get? derivatives { derivative-id: derivative-id }) ERR-DERIVATIVE-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get issuer deriv)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status deriv) STATUS-ACTIVE) ERR-INVALID-PARAMS)
    (map-set derivatives
      { derivative-id: derivative-id }
      (merge deriv { status: STATUS-CANCELLED })
    )
    (ok true)
  )
)

;; -------------------------------------------------------------------
;; Token Transfers
;; -------------------------------------------------------------------

;; Transfer derivative tokens from caller to recipient.
(define-public (transfer
    (derivative-id uint)
    (amount        uint)
    (recipient     principal)
  )
  (let (
    (deriv      (unwrap! (map-get? derivatives { derivative-id: derivative-id }) ERR-DERIVATIVE-NOT-FOUND))
    (sender-bal (get-balance-or-zero derivative-id tx-sender))
  )
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (get transferable deriv) ERR-NOT-TRANSFERABLE)
    (asserts! (is-eq (get status deriv) STATUS-ACTIVE) ERR-INVALID-PARAMS)
    (asserts! (not-expired (get expires-at deriv)) ERR-EXPIRED)
    (asserts! (>= sender-bal amount) ERR-INSUFFICIENT-BALANCE)
    (asserts! (not (is-eq tx-sender recipient)) ERR-INVALID-PARAMS)
    (map-set balances
      { derivative-id: derivative-id, holder: tx-sender }
      { amount: (- sender-bal amount) }
    )
    (map-set balances
      { derivative-id: derivative-id, holder: recipient }
      { amount: (+ (get-balance-or-zero derivative-id recipient) amount) }
    )
    (ok true)
  )
)

;; Approve a spender to move tokens on behalf of the caller.
(define-public (approve
    (derivative-id uint)
    (spender       principal)
    (amount        uint)
  )
  (begin
    (asserts! (derivative-exists derivative-id) ERR-DERIVATIVE-NOT-FOUND)
    (asserts! (not (is-eq tx-sender spender)) ERR-INVALID-PARAMS)
    (map-set allowances
      { derivative-id: derivative-id, owner: tx-sender, spender: spender }
      { amount: amount }
    )
    (ok true)
  )
)

;; Transfer tokens on behalf of owner, consuming allowance.
(define-public (transfer-from
    (derivative-id uint)
    (amount        uint)
    (owner         principal)
    (recipient     principal)
  )
  (let (
    (deriv     (unwrap! (map-get? derivatives { derivative-id: derivative-id }) ERR-DERIVATIVE-NOT-FOUND))
    (owner-bal (get-balance-or-zero derivative-id owner))
    (allowance (get-allowance-or-zero derivative-id owner tx-sender))
  )
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (get transferable deriv) ERR-NOT-TRANSFERABLE)
    (asserts! (is-eq (get status deriv) STATUS-ACTIVE) ERR-INVALID-PARAMS)
    (asserts! (not-expired (get expires-at deriv)) ERR-EXPIRED)
    (asserts! (>= owner-bal amount) ERR-INSUFFICIENT-BALANCE)
    (asserts! (>= allowance amount) ERR-INSUFFICIENT-BALANCE)
    (asserts! (not (is-eq owner recipient)) ERR-INVALID-PARAMS)
    (map-set balances
      { derivative-id: derivative-id, holder: owner }
      { amount: (- owner-bal amount) }
    )
    (map-set balances
      { derivative-id: derivative-id, holder: recipient }
      { amount: (+ (get-balance-or-zero derivative-id recipient) amount) }
    )
    (map-set allowances
      { derivative-id: derivative-id, owner: owner, spender: tx-sender }
      { amount: (- allowance amount) }
    )
    (ok true)
  )
)

;; -------------------------------------------------------------------
;; Carbon Retirement
;; -------------------------------------------------------------------

;; Permanently retire tokens, recording the CO2 offset on-chain.
;; Retired tokens are burned; the ug CO2e equivalent is returned.
(define-public (retire
    (derivative-id   uint)
    (amount          uint)
    (beneficiary     (string-ascii 128))
    (retirement-hash (buff 32))
  )
  (let (
    (deriv        (unwrap! (map-get? derivatives { derivative-id: derivative-id }) ERR-DERIVATIVE-NOT-FOUND))
    (holder-bal   (get-balance-or-zero derivative-id tx-sender))
    (co2-amount   (* amount (get co2-per-token deriv)))
    (prev-retired (default-to u0
        (get total-ug-co2e (map-get? holder-co2-retired { holder: tx-sender }))))
  )
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (is-eq (get status deriv) STATUS-ACTIVE) ERR-INVALID-PARAMS)
    (asserts! (not-expired (get expires-at deriv)) ERR-EXPIRED)
    (asserts! (>= holder-bal amount) ERR-INSUFFICIENT-BALANCE)
    ;; Burn tokens from holder
    (map-set balances
      { derivative-id: derivative-id, holder: tx-sender }
      { amount: (- holder-bal amount) }
    )
    ;; Update derivative supply accounting
    (map-set derivatives
      { derivative-id: derivative-id }
      (merge deriv {
        circulating:    (- (get circulating deriv) amount),
        retired-supply: (+ (get retired-supply deriv) amount)
      })
    )
    ;; Write immutable retirement record
    (map-set retirements
      { derivative-id: derivative-id, holder: tx-sender, retired-at: stacks-block-height }
      {
        amount:          amount,
        co2-retired:     co2-amount,
        beneficiary:     beneficiary,
        retirement-hash: retirement-hash
      }
    )
    ;; Accumulate holder CO2 ledger
    (map-set holder-co2-retired
      { holder: tx-sender }
      { total-ug-co2e: (+ prev-retired co2-amount) }
    )
    ;; Accumulate global CO2 ledger
    (var-set total-co2-retired (+ (var-get total-co2-retired) co2-amount))
    (ok co2-amount)
  )
)

;; -------------------------------------------------------------------
;; Ownership Governance
;; -------------------------------------------------------------------

(define-public (propose-owner (new-owner principal))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-OWNER)
    (var-set pending-owner (some new-owner))
    (ok true)
  )
)

;; New owner must call this to finalise the handoff.
(define-public (accept-ownership)
  (let (
    (candidate (unwrap! (var-get pending-owner) ERR-NOT-AUTHORIZED))
  )
    (asserts! (is-eq tx-sender candidate) ERR-NOT-AUTHORIZED)
    ;; CONTRACT-OWNER is a deploy-time constant; further privilege delegation
    ;; should use a proxy pattern. This clears the pending slot.
    (var-set pending-owner none)
    (ok true)
  )
)

;; -------------------------------------------------------------------
;; Read-Only Queries
;; -------------------------------------------------------------------

(define-read-only (get-product (product-id uint))
  (map-get? products { product-id: product-id })
)

(define-read-only (get-derivative (derivative-id uint))
  (map-get? derivatives { derivative-id: derivative-id })
)

(define-read-only (get-balance (derivative-id uint) (holder principal))
  (get-balance-or-zero derivative-id holder)
)

(define-read-only (get-allowance (derivative-id uint) (owner principal) (spender principal))
  (get-allowance-or-zero derivative-id owner spender)
)

(define-read-only (get-retirement
    (derivative-id uint)
    (holder        principal)
    (retired-at    uint)
  )
  (map-get? retirements
    { derivative-id: derivative-id, holder: holder, retired-at: retired-at }
  )
)

(define-read-only (get-holder-co2-retired (holder principal))
  (default-to u0
    (get total-ug-co2e (map-get? holder-co2-retired { holder: holder }))
  )
)

(define-read-only (get-global-co2-retired)
  (var-get total-co2-retired)
)

(define-read-only (get-total-derivatives-minted)
  (var-get total-derivatives-minted)
)

(define-read-only (get-oracle-info (oracle principal))
  (map-get? approved-oracles { oracle: oracle })
)

(define-read-only (get-next-product-id)
  (var-get next-product-id)
)

(define-read-only (get-next-derivative-id)
  (var-get next-derivative-id)
)

(define-read-only (get-owner-product-count (owner principal))
  (default-to u0
    (get count (map-get? owner-product-count { owner: owner }))
  )
)

;; Calculate total ug CO2e represented by `amount` tokens of a given series.
(define-read-only (calc-co2-for-amount (derivative-id uint) (amount uint))
  (match (map-get? derivatives { derivative-id: derivative-id })
    deriv (ok (* amount (get co2-per-token deriv)))
    ERR-DERIVATIVE-NOT-FOUND
  )
)

;; Returns true only when the series is ACTIVE and not past its expiry block.
(define-read-only (is-derivative-active (derivative-id uint))
  (match (map-get? derivatives { derivative-id: derivative-id })
    deriv (and
             (is-eq (get status deriv) STATUS-ACTIVE)
             (not-expired (get expires-at deriv))
           )
    false
  )
)

;; Convenience rollup of derivative series metadata.
(define-read-only (get-series-info (derivative-id uint))
  (match (map-get? derivatives { derivative-id: derivative-id })
    deriv
      (some {
        series-name:    (get series-name deriv),
        issuer:         (get issuer deriv),
        total-supply:   (get total-supply deriv),
        circulating:    (get circulating deriv),
        retired-supply: (get retired-supply deriv),
        co2-per-token:  (get co2-per-token deriv),
        transferable:   (get transferable deriv),
        status:         (get status deriv)
      })
    none
  )
)
