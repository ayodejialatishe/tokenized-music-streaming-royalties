;; Music Royalty Fractions Contract
;; Tokenizes music streaming royalties into fractional ownership shares
;; Enables automated royalty collection and distribution to token holders

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u401))
(define-constant ERR-INSUFFICIENT-BALANCE (err u402))
(define-constant ERR-INVALID-AMOUNT (err u403))
(define-constant ERR-ASSET-NOT-FOUND (err u404))
(define-constant ERR-ALREADY-EXISTS (err u405))
(define-constant ERR-INVALID-RECIPIENT (err u406))
(define-constant ERR-TRANSFER-FAILED (err u407))
(define-constant ERR-ZERO-AMOUNT (err u408))
(define-constant ERR-MAX-SUPPLY-EXCEEDED (err u409))

;; Data Variables
(define-data-var next-asset-id uint u1)
(define-data-var platform-fee-percentage uint u250) ;; 2.5% (basis points)
(define-data-var minimum-investment uint u1000000) ;; 1 STX minimum

;; Data Maps
;; Music Asset Registry
(define-map music-assets
  { asset-id: uint }
  {
    title: (string-ascii 64),
    artist: (string-ascii 64),
    creator: principal,
    total-supply: uint,
    circulating-supply: uint,
    price-per-token: uint,
    total-royalties-collected: uint,
    created-at: uint,
    is-active: bool
  }
)

;; Token Ownership Tracking
(define-map token-balances
  { asset-id: uint, owner: principal }
  { balance: uint }
)

;; Royalty Distribution Records
(define-map royalty-distributions
  { asset-id: uint, distribution-id: uint }
  {
    total-amount: uint,
    per-token-amount: uint,
    distributed-at: uint,
    source: (string-ascii 32)
  }
)

;; User Distribution Claims
(define-map user-claims
  { asset-id: uint, distribution-id: uint, user: principal }
  { claimed: bool, amount: uint }
)

;; Trading Orders
(define-map sell-orders
  { asset-id: uint, seller: principal }
  {
    amount: uint,
    price-per-token: uint,
    created-at: uint,
    is-active: bool
  }
)

;; Asset Statistics
(define-map asset-stats
  { asset-id: uint }
  {
    total-trades: uint,
    volume-traded: uint,
    last-trade-price: uint,
    average-yield: uint
  }
)

;; Distribution counters
(define-map distribution-counters
  { asset-id: uint }
  { next-distribution-id: uint }
)

;; Private Functions
(define-private (get-balance (asset-id uint) (owner principal))
  (default-to
    { balance: u0 }
    (map-get? token-balances { asset-id: asset-id, owner: owner })
  )
)

(define-private (set-balance (asset-id uint) (owner principal) (new-balance uint))
  (map-set token-balances
    { asset-id: asset-id, owner: owner }
    { balance: new-balance }
  )
)

(define-private (get-next-distribution-id (asset-id uint))
  (let ((counter (default-to { next-distribution-id: u1 }
                             (map-get? distribution-counters { asset-id: asset-id }))))
    (get next-distribution-id counter)
  )
)

(define-private (increment-distribution-id (asset-id uint))
  (let ((current-id (get-next-distribution-id asset-id)))
    (map-set distribution-counters
      { asset-id: asset-id }
      { next-distribution-id: (+ current-id u1) }
    )
    current-id
  )
)

;; Read-only Functions
(define-read-only (get-asset (asset-id uint))
  (map-get? music-assets { asset-id: asset-id })
)

(define-read-only (get-user-balance (asset-id uint) (owner principal))
  (get balance (get-balance asset-id owner))
)

(define-read-only (get-asset-stats (asset-id uint))
  (map-get? asset-stats { asset-id: asset-id })
)

(define-read-only (get-sell-order (asset-id uint) (seller principal))
  (map-get? sell-orders { asset-id: asset-id, seller: seller })
)

(define-read-only (get-distribution (asset-id uint) (distribution-id uint))
  (map-get? royalty-distributions { asset-id: asset-id, distribution-id: distribution-id })
)

(define-read-only (get-user-claim (asset-id uint) (distribution-id uint) (user principal))
  (map-get? user-claims { asset-id: asset-id, distribution-id: distribution-id, user: user })
)

(define-read-only (calculate-purchase-cost (asset-id uint) (amount uint))
  (match (get-asset asset-id)
    asset (ok (* amount (get price-per-token asset)))
    (err ERR-ASSET-NOT-FOUND)
  )
)

(define-read-only (get-platform-fee-percentage)
  (var-get platform-fee-percentage)
)

;; Public Functions

;; Create a new music asset for tokenization
(define-public (create-music-asset
  (title (string-ascii 64))
  (artist (string-ascii 64))
  (total-supply uint)
  (price-per-token uint)
)
  (let (
    (asset-id (var-get next-asset-id))
    (creator tx-sender)
  )
    (asserts! (> total-supply u0) (err ERR-INVALID-AMOUNT))
    (asserts! (> price-per-token u0) (err ERR-INVALID-AMOUNT))
    (asserts! (< (len title) u65) (err ERR-INVALID-AMOUNT))
    (asserts! (< (len artist) u65) (err ERR-INVALID-AMOUNT))
    
    ;; Create the asset
    (map-set music-assets
      { asset-id: asset-id }
      {
        title: title,
        artist: artist,
        creator: creator,
        total-supply: total-supply,
        circulating-supply: u0,
        price-per-token: price-per-token,
        total-royalties-collected: u0,
        created-at: block-height,
        is-active: true
      }
    )
    
    ;; Initialize asset stats
    (map-set asset-stats
      { asset-id: asset-id }
      {
        total-trades: u0,
        volume-traded: u0,
        last-trade-price: price-per-token,
        average-yield: u0
      }
    )
    
    ;; Give all tokens to creator initially
    (set-balance asset-id creator total-supply)
    
    ;; Increment next asset ID
    (var-set next-asset-id (+ asset-id u1))
    
    (ok asset-id)
  )
)

;; Purchase tokens from the primary market
(define-public (purchase-tokens (asset-id uint) (amount uint))
  (let (
    (asset (unwrap! (get-asset asset-id) (err ERR-ASSET-NOT-FOUND)))
    (cost (unwrap! (calculate-purchase-cost asset-id amount) (err ERR-INVALID-AMOUNT)))
    (creator (get creator asset))
    (buyer tx-sender)
    (creator-balance (get-user-balance asset-id creator))
  )
    (asserts! (get is-active asset) (err ERR-ASSET-NOT-FOUND))
    (asserts! (> amount u0) (err ERR-ZERO-AMOUNT))
    (asserts! (>= creator-balance amount) (err ERR-INSUFFICIENT-BALANCE))
    (asserts! (>= cost (var-get minimum-investment)) (err ERR-INVALID-AMOUNT))
    
    ;; Transfer STX from buyer to creator
    (unwrap! (stx-transfer? cost buyer creator) (err ERR-TRANSFER-FAILED))
    
    ;; Transfer tokens from creator to buyer
    (set-balance asset-id creator (- creator-balance amount))
    (set-balance asset-id buyer (+ (get-user-balance asset-id buyer) amount))
    
    ;; Update circulating supply
    (map-set music-assets
      { asset-id: asset-id }
      (merge asset { circulating-supply: (+ (get circulating-supply asset) amount) })
    )
    
    (ok true)
  )
)

;; Create a sell order in the secondary market
(define-public (create-sell-order (asset-id uint) (amount uint) (price-per-token uint))
  (let (
    (seller tx-sender)
    (seller-balance (get-user-balance asset-id seller))
  )
    (asserts! (> amount u0) (err ERR-ZERO-AMOUNT))
    (asserts! (> price-per-token u0) (err ERR-ZERO-AMOUNT))
    (asserts! (>= seller-balance amount) (err ERR-INSUFFICIENT-BALANCE))
    
    ;; Create the sell order
    (map-set sell-orders
      { asset-id: asset-id, seller: seller }
      {
        amount: amount,
        price-per-token: price-per-token,
        created-at: block-height,
        is-active: true
      }
    )
    
    (ok true)
  )
)

;; Buy tokens from a sell order
(define-public (buy-from-order (asset-id uint) (seller principal) (amount uint))
  (let (
    (order (unwrap! (get-sell-order asset-id seller) (err ERR-ASSET-NOT-FOUND)))
    (buyer tx-sender)
    (cost (* amount (get price-per-token order)))
    (platform-fee (/ (* cost (var-get platform-fee-percentage)) u10000))
    (seller-proceeds (- cost platform-fee))
    (seller-balance (get-user-balance asset-id seller))
  )
    (asserts! (get is-active order) (err ERR-ASSET-NOT-FOUND))
    (asserts! (> amount u0) (err ERR-ZERO-AMOUNT))
    (asserts! (<= amount (get amount order)) (err ERR-INSUFFICIENT-BALANCE))
    (asserts! (>= seller-balance amount) (err ERR-INSUFFICIENT-BALANCE))
    
    ;; Transfer STX from buyer to seller (minus platform fee)
    (unwrap! (stx-transfer? seller-proceeds buyer seller) (err ERR-TRANSFER-FAILED))
    ;; Transfer platform fee to contract owner
    (unwrap! (stx-transfer? platform-fee buyer CONTRACT-OWNER) (err ERR-TRANSFER-FAILED))
    
    ;; Transfer tokens
    (set-balance asset-id seller (- seller-balance amount))
    (set-balance asset-id buyer (+ (get-user-balance asset-id buyer) amount))
    
    ;; Update or remove the sell order
    (if (is-eq amount (get amount order))
      ;; Remove order if fully filled
      (map-delete sell-orders { asset-id: asset-id, seller: seller })
      ;; Update order with remaining amount
      (map-set sell-orders
        { asset-id: asset-id, seller: seller }
        (merge order { amount: (- (get amount order) amount) })
      )
    )
    
    ;; Update asset statistics
    (let ((stats (default-to
                   { total-trades: u0, volume-traded: u0, last-trade-price: u0, average-yield: u0 }
                   (get-asset-stats asset-id))))
      (map-set asset-stats
        { asset-id: asset-id }
        {
          total-trades: (+ (get total-trades stats) u1),
          volume-traded: (+ (get volume-traded stats) cost),
          last-trade-price: (get price-per-token order),
          average-yield: (get average-yield stats)
        }
      )
    )
    
    (ok true)
  )
)

;; Distribute royalties to token holders
(define-public (distribute-royalties (asset-id uint) (total-amount uint) (source (string-ascii 32)))
  (let (
    (asset (unwrap! (get-asset asset-id) (err ERR-ASSET-NOT-FOUND)))
    (circulating-supply (get circulating-supply asset))
    (distribution-id (increment-distribution-id asset-id))
    (per-token-amount (if (> circulating-supply u0) (/ total-amount circulating-supply) u0))
  )
    (asserts! (is-eq tx-sender (get creator asset)) (err ERR-NOT-AUTHORIZED))
    (asserts! (> total-amount u0) (err ERR-ZERO-AMOUNT))
    (asserts! (> circulating-supply u0) (err ERR-INVALID-AMOUNT))
    
    ;; Record the distribution
    (map-set royalty-distributions
      { asset-id: asset-id, distribution-id: distribution-id }
      {
        total-amount: total-amount,
        per-token-amount: per-token-amount,
        distributed-at: block-height,
        source: source
      }
    )
    
    ;; Update total royalties collected
    (map-set music-assets
      { asset-id: asset-id }
      (merge asset { total-royalties-collected: (+ (get total-royalties-collected asset) total-amount) })
    )
    
    (ok distribution-id)
  )
)

;; Claim distributed royalties
(define-public (claim-royalties (asset-id uint) (distribution-id uint))
  (let (
    (claimer tx-sender)
    (distribution (unwrap! (get-distribution asset-id distribution-id) (err ERR-ASSET-NOT-FOUND)))
    (user-balance (get-user-balance asset-id claimer))
    (claim-amount (* user-balance (get per-token-amount distribution)))
    (existing-claim (get-user-claim asset-id distribution-id claimer))
  )
    (asserts! (> user-balance u0) (err ERR-INSUFFICIENT-BALANCE))
    (asserts! (> claim-amount u0) (err ERR-ZERO-AMOUNT))
    (asserts! (is-none existing-claim) (err ERR-ALREADY-EXISTS))
    
    ;; Record the claim
    (map-set user-claims
      { asset-id: asset-id, distribution-id: distribution-id, user: claimer }
      { claimed: true, amount: claim-amount }
    )
    
    ;; Transfer STX to claimer (assuming contract holds the funds)
    ;; Note: In a real implementation, this would require the contract to hold STX
    ;; For this demo, we'll just record the claim
    
    (ok claim-amount)
  )
)

;; Cancel a sell order
(define-public (cancel-sell-order (asset-id uint))
  (let (
    (seller tx-sender)
    (order (unwrap! (get-sell-order asset-id seller) (err ERR-ASSET-NOT-FOUND)))
  )
    (asserts! (get is-active order) (err ERR-ASSET-NOT-FOUND))
    
    (map-delete sell-orders { asset-id: asset-id, seller: seller })
    (ok true)
  )
)

;; Update platform fee (only contract owner)
(define-public (set-platform-fee (new-fee-percentage uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) (err ERR-NOT-AUTHORIZED))
    (asserts! (<= new-fee-percentage u1000) (err ERR-INVALID-AMOUNT)) ;; Max 10%
    (var-set platform-fee-percentage new-fee-percentage)
    (ok true)
  )
)
