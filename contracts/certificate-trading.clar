;; certificate-trading
;; Smart contract to enable peer-to-peer trading of renewable energy certificates (RECs)

;; constants and errors
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-FOUND (err u300))
(define-constant ERR-NOT-AUTHORIZED (err u301))
(define-constant ERR-INVALID-PARAMS (err u302))
(define-constant ERR-LISTING-CLOSED (err u303))
(define-constant ERR-INSUFFICIENT-AMOUNT (err u304))
(define-constant ERR-ALREADY-PURCHASED (err u305))
(define-constant ERR-NOT-SELLER (err u306))
(define-constant ERR-NOT-BUYER (err u307))
(define-constant ERR-ESCROW-EMPTY (err u308))

;; status enumerations
(define-constant STATUS-OPEN u1)
(define-constant STATUS-CANCELLED u2)
(define-constant STATUS-SOLD u3)
(define-constant STATUS-SETTLED u4)

;; data vars
(define-data-var next-listing-id uint u1)
(define-data-var total-listings uint u0)
(define-data-var open-listings uint u0)
(define-data-var total-volume uint u0) ;; cumulative price amounts

;; data maps
(define-map listings
  { listing-id: uint }
  {
    certificate-id: uint,
    seller: principal,
    price: uint,                ;; price in microSTX (denominated as uint for simplicity)
    created-at: uint,
    expires-at: uint,
    status: uint,
    buyer: (optional principal)
  }
)

(define-map user-stats
  { user: principal }
  { sold-count: uint, bought-count: uint, volume-sold: uint, volume-bought: uint }
)

(define-map escrow
  { listing-id: uint }
  { amount: uint }
)

(define-map certificate-ownership
  { certificate-id: uint }
  { owner: principal }
)

;; private helpers

(define-private (inc (x uint)) (+ x u1))

(define-private (is-open (status uint)) (is-eq status STATUS-OPEN))

(define-private (get-now) stacks-block-height)

(define-private (ensure-ownership (certificate-id uint))
  (match (map-get? certificate-ownership { certificate-id: certificate-id })
    data (is-eq (get owner data) tx-sender)
    false
  )
)

(define-private (set-ownership (certificate-id uint) (new-owner principal))
  (map-set certificate-ownership { certificate-id: certificate-id } { owner: new-owner })
)

(define-private (bump-user-sold (seller principal) (amount uint))
  (let (
        (s (default-to { sold-count: u0, bought-count: u0, volume-sold: u0, volume-bought: u0 }
                        (map-get? user-stats { user: seller })))
       )
    (map-set user-stats { user: seller }
      {
        sold-count: (inc (get sold-count s)),
        bought-count: (get bought-count s),
        volume-sold: (+ (get volume-sold s) amount),
        volume-bought: (get volume-bought s)
      }
    )
  )
)

(define-private (bump-user-bought (buyer principal) (amount uint))
  (let (
        (s (default-to { sold-count: u0, bought-count: u0, volume-sold: u0, volume-bought: u0 }
                        (map-get? user-stats { user: buyer })))
       )
    (map-set user-stats { user: buyer }
      {
        sold-count: (get sold-count s),
        bought-count: (inc (get bought-count s)),
        volume-sold: (get volume-sold s),
        volume-bought: (+ (get volume-bought s) amount)
      }
    )
  )
)

;; public functions

;; Register initial ownership of a certificate (for demo/testing)
(define-public (register-ownership (certificate-id uint))
  (begin
    (set-ownership certificate-id tx-sender)
    (ok true)
  )
)

;; Create a listing to sell a certificate
(define-public (create-listing (certificate-id uint) (price uint) (duration-days uint))
  (let (
        (now (get-now))
        (listing-id (var-get next-listing-id))
      )
    (asserts! (> price u0) ERR-INVALID-PARAMS)
    (asserts! (> duration-days u0) ERR-INVALID-PARAMS)
    (asserts! (ensure-ownership certificate-id) ERR-NOT-AUTHORIZED)

    (map-set listings { listing-id: listing-id }
      {
        certificate-id: certificate-id,
        seller: tx-sender,
        price: price,
        created-at: now,
        expires-at: (+ now (* duration-days u144)), ;; approx blocks/day
        status: STATUS-OPEN,
        buyer: none
      }
    )
    (var-set next-listing-id (inc listing-id))
    (var-set total-listings (inc (var-get total-listings)))
    (var-set open-listings (inc (var-get open-listings)))
    (ok listing-id)
  )
)

;; Cancel a listing (seller only)
(define-public (cancel-listing (listing-id uint))
  (let ((l (unwrap! (map-get? listings { listing-id: listing-id }) ERR-NOT-FOUND)))
    (asserts! (is-eq (get seller l) tx-sender) ERR-NOT-SELLER)
    (asserts! (is-open (get status l)) ERR-LISTING-CLOSED)
    (map-set listings { listing-id: listing-id } (merge l { status: STATUS-CANCELLED }))
    (var-set open-listings (- (var-get open-listings) u1))
    (ok true)
  )
)

;; Buyer deposits price into escrow and marks interest
(define-public (purchase-intent (listing-id uint) (amount uint))
  (let ((l (unwrap! (map-get? listings { listing-id: listing-id }) ERR-NOT-FOUND)))
    (asserts! (is-open (get status l)) ERR-LISTING-CLOSED)
    (asserts! (>= amount (get price l)) ERR-INSUFFICIENT-AMOUNT)
    ;; record escrow amount
    (map-set escrow { listing-id: listing-id } { amount: amount })
    ;; mark buyer on listing
    (map-set listings { listing-id: listing-id } (merge l { buyer: (some tx-sender) }))
    (ok true)
  )
)

;; Seller settles the sale, transferring ownership and releasing escrow
(define-public (settle-sale (listing-id uint))
  (let (
        (l (unwrap! (map-get? listings { listing-id: listing-id }) ERR-NOT-FOUND))
        (e (map-get? escrow { listing-id: listing-id }))
      )
    (asserts! (is-eq (get seller l) tx-sender) ERR-NOT-SELLER)
    (asserts! (is-open (get status l)) ERR-LISTING-CLOSED)
    (asserts! (is-some (get buyer l)) ERR-INVALID-PARAMS)
    (asserts! (is-some e) ERR-ESCROW-EMPTY)

    (let (
          (buyer (unwrap! (get buyer l) ERR-INVALID-PARAMS))
          (escrow-amount (get amount (unwrap! e ERR-ESCROW-EMPTY)))
        )
      ;; transfer ownership
      (set-ownership (get certificate-id l) buyer)
      ;; update listing status
      (map-set listings { listing-id: listing-id } (merge l { status: STATUS-SOLD }))
      ;; update stats
      (bump-user-sold (get seller l) escrow-amount)
      (bump-user-bought buyer escrow-amount)
      (var-set total-volume (+ (var-get total-volume) escrow-amount))
      (var-set open-listings (- (var-get open-listings) u1))
      (ok true)
    )
  )
)

;; Finalize settlement (idempotent marker)
(define-public (finalize-settlement (listing-id uint))
  (let ((l (unwrap! (map-get? listings { listing-id: listing-id }) ERR-NOT-FOUND)))
    (asserts! (or (is-eq (get seller l) tx-sender)
                  (match (get buyer l) b (is-eq b tx-sender) false)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status l) STATUS-SOLD) ERR-LISTING-CLOSED)
    (map-set listings { listing-id: listing-id } (merge l { status: STATUS-SETTLED }))
    ;; clear escrow record if exists
    (map-delete escrow { listing-id: listing-id })
    (ok true)
  )
)

;; read-only accessors

(define-read-only (get-listing (listing-id uint))
  (map-get? listings { listing-id: listing-id })
)

(define-read-only (get-user-stats (user principal))
  (map-get? user-stats { user: user })
)

(define-read-only (get-escrow (listing-id uint))
  (map-get? escrow { listing-id: listing-id })
)

(define-read-only (get-ownership (certificate-id uint))
  (map-get? certificate-ownership { certificate-id: certificate-id })
)

(define-read-only (get-contract-stats)
  {
    next-listing-id: (var-get next-listing-id),
    total-listings: (var-get total-listings),
    open-listings: (var-get open-listings),
    total-volume: (var-get total-volume)
  }
)
