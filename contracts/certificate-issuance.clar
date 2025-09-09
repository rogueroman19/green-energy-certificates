;; certificate-issuance
;; Smart contract for issuing renewable energy certificates

;; constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-invalid-params (err u102))

;; data vars
(define-data-var next-certificate-id uint u1)
(define-data-var total-certificates uint u0)
(define-data-var total-energy-certified uint u0)

;; data maps
(define-map certificates
  { certificate-id: uint }
  {
    issuer: principal,
    owner: principal,
    energy-amount: uint,
    energy-source: uint,
    generation-period: (string-ascii 20),
    facility-id: (string-ascii 50),
    issue-block: uint,
    retired: bool
  }
)

(define-map facility-certificates
  { facility-id: (string-ascii 50) }
  { certificate-count: uint, total-energy: uint }
)

;; public functions

(define-public (issue-certificate
  (energy-amount uint)
  (energy-source uint)
  (generation-period (string-ascii 20))
  (facility-id (string-ascii 50))
  )
  (let
    (
      (certificate-id (var-get next-certificate-id))
    )
    (asserts! (> energy-amount u0) err-invalid-params)
    (asserts! (and (>= energy-source u1) (<= energy-source u5)) err-invalid-params)
    
    (map-set certificates
      { certificate-id: certificate-id }
      {
        issuer: tx-sender,
        owner: tx-sender,
        energy-amount: energy-amount,
        energy-source: energy-source,
        generation-period: generation-period,
        facility-id: facility-id,
        issue-block: stacks-block-height,
        retired: false
      }
    )
    
    (var-set next-certificate-id (+ certificate-id u1))
    (var-set total-certificates (+ (var-get total-certificates) u1))
    (var-set total-energy-certified (+ (var-get total-energy-certified) energy-amount))
    
    (ok certificate-id)
  )
)

(define-public (transfer-certificate (certificate-id uint) (new-owner principal))
  (let
    (
      (certificate (unwrap! (map-get? certificates { certificate-id: certificate-id }) err-not-found))
    )
    (asserts! (is-eq (get owner certificate) tx-sender) err-owner-only)
    (asserts! (not (get retired certificate)) err-invalid-params)
    
    (map-set certificates
      { certificate-id: certificate-id }
      (merge certificate { owner: new-owner })
    )
    (ok true)
  )
)

(define-public (retire-certificate (certificate-id uint))
  (let
    (
      (certificate (unwrap! (map-get? certificates { certificate-id: certificate-id }) err-not-found))
    )
    (asserts! (is-eq (get owner certificate) tx-sender) err-owner-only)
    (asserts! (not (get retired certificate)) err-invalid-params)
    
    (map-set certificates
      { certificate-id: certificate-id }
      (merge certificate { retired: true })
    )
    (ok true)
  )
)

;; read only functions

(define-read-only (get-certificate (certificate-id uint))
  (map-get? certificates { certificate-id: certificate-id })
)

(define-read-only (get-contract-stats)
  {
    total-certificates: (var-get total-certificates),
    total-energy-certified: (var-get total-energy-certified),
    next-certificate-id: (var-get next-certificate-id)
  }
)

(define-read-only (is-certificate-active (certificate-id uint))
  (match (map-get? certificates { certificate-id: certificate-id })
    certificate (not (get retired certificate))
    false
  )
)
