;; RefugeDAO Aid Distribution Contract
;; Manages aid distribution, beneficiary tracking, and transparency

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_NOT_AUTHORIZED (err u100))
(define-constant ERR_BENEFICIARY_NOT_FOUND (err u101))
(define-constant ERR_DISTRIBUTION_NOT_FOUND (err u102))
(define-constant ERR_ALREADY_REGISTERED (err u103))
(define-constant ERR_INVALID_AMOUNT (err u104))
(define-constant ERR_INSUFFICIENT_FUNDS (err u105))
(define-constant ERR_INVALID_VERIFICATION_STATUS (err u106))
(define-constant ERR_DISTRIBUTION_ALREADY_CONFIRMED (err u107))
(define-constant ERR_INVALID_AID_TYPE (err u108))
(define-constant ERR_EMERGENCY_ONLY (err u109))
(define-constant ERR_FAMILY_SIZE_INVALID (err u110))

;; Verification status constants
(define-constant STATUS_PENDING "pending")
(define-constant STATUS_VERIFIED "verified")
(define-constant STATUS_REJECTED "rejected")
(define-constant STATUS_UNDER_REVIEW "under-review")

;; Aid type constants
(define-constant AID_EMERGENCY "emergency")
(define-constant AID_HOUSING "housing")
(define-constant AID_MEDICAL "medical")
(define-constant AID_EDUCATION "education")
(define-constant AID_FOOD "food")

;; Distribution status constants
(define-constant DIST_PENDING "pending")
(define-constant DIST_APPROVED "approved")
(define-constant DIST_DISTRIBUTED "distributed")
(define-constant DIST_CONFIRMED "confirmed")
(define-constant DIST_FAILED "failed")

;; Data variables
(define-data-var admin principal CONTRACT_OWNER)
(define-data-var total-beneficiaries uint u0)
(define-data-var total-distributions uint u0)
(define-data-var total-aid-distributed uint u0)
(define-data-var emergency-fund uint u0)
(define-data-var verified-partners (list 50 principal) (list))

;; Beneficiary profiles
(define-map beneficiaries
  uint ;; beneficiary-id
  {
    registered-by: principal,
    verification-status: (string-ascii 20),
    location: (string-ascii 50),
    family-size: uint,
    urgent-needs: (list 5 (string-ascii 30)),
    registration-date: uint,
    last-aid-received: (optional uint),
    total-aid-received: uint,
    verification-documents: (list 3 (string-ascii 100)),
    emergency-contact: (optional (string-ascii 100)),
    verification-notes: (optional (string-ascii 200))
  }
)

;; Aid distribution records
(define-map aid-distributions
  uint ;; distribution-id
  {
    beneficiary-id: uint,
    aid-type: (string-ascii 20),
    amount: uint,
    distribution-date: uint,
    distributor: principal,
    location: (string-ascii 50),
    status: (string-ascii 20),
    confirmation-required: bool,
    delivery-confirmation: (optional uint),
    notes: (optional (string-ascii 200)),
    emergency-priority: bool
  }
)

;; Aid requests from beneficiaries
(define-map aid-requests
  uint ;; request-id
  {
    beneficiary-id: uint,
    aid-type: (string-ascii 20),
    requested-amount: uint,
    justification: (string-ascii 300),
    urgency-level: uint, ;; 1-5 scale
    request-date: uint,
    status: (string-ascii 20),
    reviewed-by: (optional principal),
    review-notes: (optional (string-ascii 200))
  }
)

;; Geographic aid tracking
(define-map location-aid-totals
  (string-ascii 50) ;; location
  {
    total-beneficiaries: uint,
    total-aid-distributed: uint,
    emergency-distributions: uint,
    last-distribution: uint
  }
)

;; Admin functions
(define-public (set-admin (new-admin principal))
  (begin
    (asserts! (is-eq tx-sender (var-get admin)) ERR_NOT_AUTHORIZED)
    (var-set admin new-admin)
    (ok true)
  )
)

(define-public (add-verified-partner (partner principal))
  (let (
    (current-partners (var-get verified-partners))
  )
    (begin
      (asserts! (is-eq tx-sender (var-get admin)) ERR_NOT_AUTHORIZED)
      (var-set verified-partners 
        (match (as-max-len? (append current-partners partner) u50)
          updated-partners updated-partners
          current-partners))
      (ok true)
    )
  )
)

;; Beneficiary registration and management
(define-public (register-beneficiary
  (location (string-ascii 50))
  (family-size uint)
  (urgent-needs (list 5 (string-ascii 30)))
  (verification-documents (list 3 (string-ascii 100)))
  (emergency-contact (optional (string-ascii 100)))
)
  (let (
    (beneficiary-id (+ (var-get total-beneficiaries) u1))
  )
    (begin
      (asserts! (> family-size u0) ERR_FAMILY_SIZE_INVALID)
      (asserts! (<= family-size u20) ERR_FAMILY_SIZE_INVALID) ;; Max 20 family members
      
      (map-set beneficiaries beneficiary-id {
        registered-by: tx-sender,
        verification-status: STATUS_PENDING,
        location: location,
        family-size: family-size,
        urgent-needs: urgent-needs,
        registration-date: burn-block-height,
        last-aid-received: none,
        total-aid-received: u0,
        verification-documents: verification-documents,
        emergency-contact: emergency-contact,
        verification-notes: none
      })
      
      ;; Update location statistics
      (update-location-stats location u1 u0)
      
      (var-set total-beneficiaries beneficiary-id)
      (ok beneficiary-id)
    )
  )
)

(define-public (verify-beneficiary
  (beneficiary-id uint)
  (verification-status (string-ascii 20))
  (verification-notes (optional (string-ascii 200)))
)
  (let (
    (beneficiary (unwrap! (map-get? beneficiaries beneficiary-id) ERR_BENEFICIARY_NOT_FOUND))
  )
    (begin
      (asserts! (or (is-eq tx-sender (var-get admin))
                    (is-some (index-of (var-get verified-partners) tx-sender))) ERR_NOT_AUTHORIZED)
      (asserts! (or (is-eq verification-status STATUS_VERIFIED)
                    (is-eq verification-status STATUS_REJECTED)
                    (is-eq verification-status STATUS_UNDER_REVIEW)) ERR_INVALID_VERIFICATION_STATUS)
      
      (map-set beneficiaries beneficiary-id (merge beneficiary {
        verification-status: verification-status,
        verification-notes: verification-notes
      }))
      
      (ok verification-status)
    )
  )
)

;; Aid distribution functions
(define-public (distribute-aid
  (beneficiary-id uint)
  (aid-type (string-ascii 20))
  (amount uint)
  (location (string-ascii 50))
  (notes (optional (string-ascii 200)))
  (emergency-priority bool)
)
  (let (
    (distribution-id (+ (var-get total-distributions) u1))
    (beneficiary (unwrap! (map-get? beneficiaries beneficiary-id) ERR_BENEFICIARY_NOT_FOUND))
  )
    (begin
      (asserts! (or (is-eq tx-sender (var-get admin))
                    (is-some (index-of (var-get verified-partners) tx-sender))) ERR_NOT_AUTHORIZED)
      (asserts! (is-eq (get verification-status beneficiary) STATUS_VERIFIED) ERR_INVALID_VERIFICATION_STATUS)
      (asserts! (> amount u0) ERR_INVALID_AMOUNT)
      
      ;; Validate aid type
      (asserts! (or (is-eq aid-type AID_EMERGENCY)
                    (is-eq aid-type AID_HOUSING)
                    (is-eq aid-type AID_MEDICAL)
                    (is-eq aid-type AID_EDUCATION)
                    (is-eq aid-type AID_FOOD)) ERR_INVALID_AID_TYPE)
      
      ;; Create distribution record
      (map-set aid-distributions distribution-id {
        beneficiary-id: beneficiary-id,
        aid-type: aid-type,
        amount: amount,
        distribution-date: burn-block-height,
        distributor: tx-sender,
        location: location,
        status: DIST_APPROVED,
        confirmation-required: (not emergency-priority),
        delivery-confirmation: none,
        notes: notes,
        emergency-priority: emergency-priority
      })
      
      ;; Update beneficiary statistics
      (map-set beneficiaries beneficiary-id (merge beneficiary {
        last-aid-received: (some burn-block-height),
        total-aid-received: (+ (get total-aid-received beneficiary) amount)
      }))
      
      ;; Update global statistics
      (var-set total-distributions distribution-id)
      (var-set total-aid-distributed (+ (var-get total-aid-distributed) amount))
      
      ;; Update location statistics
      (update-location-stats location u0 amount)
      
      (ok distribution-id)
    )
  )
)

(define-public (confirm-aid-delivery
  (distribution-id uint)
  (delivery-notes (optional (string-ascii 200)))
)
  (let (
    (distribution (unwrap! (map-get? aid-distributions distribution-id) ERR_DISTRIBUTION_NOT_FOUND))
  )
    (begin
      ;; Allow beneficiary, distributor, or admin to confirm
      (asserts! (or (is-eq tx-sender (var-get admin))
                    (is-eq tx-sender (get distributor distribution))
                    (is-some (index-of (var-get verified-partners) tx-sender))) ERR_NOT_AUTHORIZED)
      (asserts! (is-eq (get status distribution) DIST_APPROVED) ERR_DISTRIBUTION_ALREADY_CONFIRMED)
      
      (map-set aid-distributions distribution-id (merge distribution {
        status: DIST_CONFIRMED,
        delivery-confirmation: (some burn-block-height),
        notes: delivery-notes
      }))
      
      (ok true)
    )
  )
)

;; Aid request system
(define-public (create-aid-request
  (beneficiary-id uint)
  (aid-type (string-ascii 20))
  (requested-amount uint)
  (justification (string-ascii 300))
  (urgency-level uint)
)
  (let (
    (request-id (+ (var-get total-distributions) u1000)) ;; Offset to avoid ID conflicts
    (beneficiary (unwrap! (map-get? beneficiaries beneficiary-id) ERR_BENEFICIARY_NOT_FOUND))
  )
    (begin
      (asserts! (is-eq tx-sender (get registered-by beneficiary)) ERR_NOT_AUTHORIZED)
      (asserts! (is-eq (get verification-status beneficiary) STATUS_VERIFIED) ERR_INVALID_VERIFICATION_STATUS)
      (asserts! (> requested-amount u0) ERR_INVALID_AMOUNT)
      (asserts! (and (>= urgency-level u1) (<= urgency-level u5)) ERR_INVALID_AMOUNT)
      
      (map-set aid-requests request-id {
        beneficiary-id: beneficiary-id,
        aid-type: aid-type,
        requested-amount: requested-amount,
        justification: justification,
        urgency-level: urgency-level,
        request-date: burn-block-height,
        status: STATUS_PENDING,
        reviewed-by: none,
        review-notes: none
      })
      
      (ok request-id)
    )
  )
)

(define-public (review-aid-request
  (request-id uint)
  (approval-status (string-ascii 20))
  (review-notes (optional (string-ascii 200)))
)
  (let (
    (request (unwrap! (map-get? aid-requests request-id) ERR_DISTRIBUTION_NOT_FOUND))
  )
    (begin
      (asserts! (or (is-eq tx-sender (var-get admin))
                    (is-some (index-of (var-get verified-partners) tx-sender))) ERR_NOT_AUTHORIZED)
      (asserts! (is-eq (get status request) STATUS_PENDING) ERR_DISTRIBUTION_ALREADY_CONFIRMED)
      
      (map-set aid-requests request-id (merge request {
        status: approval-status,
        reviewed-by: (some tx-sender),
        review-notes: review-notes
      }))
      
      (ok approval-status)
    )
  )
)

;; Emergency aid functions
(define-public (deposit-emergency-fund (amount uint))
  (begin
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (var-set emergency-fund (+ (var-get emergency-fund) amount))
    (ok amount)
  )
)

(define-public (emergency-aid-distribution
  (beneficiary-id uint)
  (amount uint)
  (location (string-ascii 50))
  (emergency-notes (string-ascii 200))
)
  (let (
    (beneficiary (unwrap! (map-get? beneficiaries beneficiary-id) ERR_BENEFICIARY_NOT_FOUND))
  )
    (begin
      (asserts! (>= (var-get emergency-fund) amount) ERR_INSUFFICIENT_FUNDS)
      (asserts! (or (is-eq tx-sender (var-get admin))
                    (is-some (index-of (var-get verified-partners) tx-sender))) ERR_NOT_AUTHORIZED)
      
      ;; Process emergency distribution
      (try! (distribute-aid beneficiary-id AID_EMERGENCY amount location (some emergency-notes) true))
      
      ;; Deduct from emergency fund
      (var-set emergency-fund (- (var-get emergency-fund) amount))
      
      (ok amount)
    )
  )
)

;; Read-only functions

;; Get beneficiary information
(define-read-only (get-beneficiary (beneficiary-id uint))
  (map-get? beneficiaries beneficiary-id)
)

;; Get distribution details
(define-read-only (get-distribution (distribution-id uint))
  (map-get? aid-distributions distribution-id)
)

;; Get aid request details
(define-read-only (get-aid-request (request-id uint))
  (map-get? aid-requests request-id)
)

;; Get location statistics
(define-read-only (get-location-stats (location (string-ascii 50)))
  (default-to
    { total-beneficiaries: u0, total-aid-distributed: u0, emergency-distributions: u0, last-distribution: u0 }
    (map-get? location-aid-totals location)
  )
)

;; Get platform statistics
(define-read-only (get-platform-stats)
  {
    total-beneficiaries: (var-get total-beneficiaries),
    total-distributions: (var-get total-distributions),
    total-aid-distributed: (var-get total-aid-distributed),
    emergency-fund-balance: (var-get emergency-fund)
  }
)

;; Get verified partners list
(define-read-only (get-verified-partners)
  (var-get verified-partners)
)

;; Check if address is verified partner
(define-read-only (is-verified-partner (partner principal))
  (is-some (index-of (var-get verified-partners) partner))
)

;; Private helper functions

(define-private (update-location-stats (location (string-ascii 50)) (new-beneficiaries uint) (aid-amount uint))
  (let (
    (current-stats (default-to 
                     { total-beneficiaries: u0, total-aid-distributed: u0, emergency-distributions: u0, last-distribution: u0 }
                     (map-get? location-aid-totals location)))
  )
    (map-set location-aid-totals location {
      total-beneficiaries: (+ (get total-beneficiaries current-stats) new-beneficiaries),
      total-aid-distributed: (+ (get total-aid-distributed current-stats) aid-amount),
      emergency-distributions: (get emergency-distributions current-stats),
      last-distribution: (if (> aid-amount u0) burn-block-height (get last-distribution current-stats))
    })
    true
  )
)

;; title: aid-distribution
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

