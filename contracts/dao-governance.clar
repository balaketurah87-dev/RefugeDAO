;; RefugeDAO Governance Contract
;; Manages community governance, treasury, and stakeholder coordination

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_NOT_AUTHORIZED (err u200))
(define-constant ERR_PROPOSAL_NOT_FOUND (err u201))
(define-constant ERR_VOTING_PERIOD_ENDED (err u202))
(define-constant ERR_VOTING_PERIOD_ACTIVE (err u203))
(define-constant ERR_ALREADY_VOTED (err u204))
(define-constant ERR_INSUFFICIENT_TOKENS (err u205))
(define-constant ERR_PROPOSAL_NOT_APPROVED (err u206))
(define-constant ERR_EXECUTION_DELAY_NOT_MET (err u207))
(define-constant ERR_ALREADY_EXECUTED (err u208))
(define-constant ERR_NOT_MEMBER (err u209))
(define-constant ERR_INVALID_THRESHOLD (err u210))
(define-constant ERR_INSUFFICIENT_TREASURY_FUNDS (err u211))

;; Proposal status constants
(define-constant STATUS_ACTIVE "active")
(define-constant STATUS_PASSED "passed")
(define-constant STATUS_FAILED "failed")
(define-constant STATUS_EXECUTED "executed")
(define-constant STATUS_CANCELLED "cancelled")

;; Proposal categories
(define-constant CATEGORY_BUDGET "budget")
(define-constant CATEGORY_POLICY "policy")
(define-constant CATEGORY_EMERGENCY "emergency")
(define-constant CATEGORY_PARTNERSHIP "partnership")
(define-constant CATEGORY_PLATFORM "platform")

;; Governance parameters
(define-constant VOTING_THRESHOLD u51) ;; 51% of total tokens
(define-constant MIN_EXECUTION_DELAY u86400) ;; 24 hours in seconds
(define-constant MAX_VOTING_PERIOD u1209600) ;; 14 days in seconds
(define-constant MIN_PROPOSAL_THRESHOLD u100) ;; Minimum tokens to create proposal
(define-constant EMERGENCY_VOTING_PERIOD u86400) ;; 24 hours for emergency proposals

;; Data variables
(define-data-var dao-admin principal CONTRACT_OWNER)
(define-data-var total-proposals uint u0)
(define-data-var total-refuge-tokens uint u10000000) ;; 10M total REFUGE tokens
(define-data-var treasury-balance uint u0)
(define-data-var total-donations uint u0)
(define-data-var active-members uint u0)

;; Member management
(define-map dao-members
  principal
  {
    refuge-tokens: uint,
    reputation-score: uint,
    member-since: uint,
    is-active: bool,
    total-votes-cast: uint,
    proposals-created: uint,
    member-type: (string-ascii 20) ;; donor, volunteer, beneficiary, partner
  }
)

;; Proposal structure
(define-map proposals
  uint ;; proposal-id
  {
    creator: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    category: (string-ascii 20),
    budget-impact: uint,
    votes-for: uint,
    votes-against: uint,
    total-votes: uint,
    status: (string-ascii 20),
    created-at: uint,
    voting-ends: uint,
    execution-delay: uint,
    executed-at: (optional uint),
    beneficiary-impact: (optional uint)
  }
)

;; Vote tracking
(define-map votes
  {proposal-id: uint, voter: principal}
  {
    support: bool,
    token-weight: uint,
    voted-at: uint,
    justification: (optional (string-ascii 200))
  }
)

;; Donation tracking
(define-map donations
  uint ;; donation-id
  {
    donor: principal,
    amount: uint,
    donation-date: uint,
    purpose: (optional (string-ascii 100)),
    is-recurring: bool,
    tax-deductible: bool
  }
)

;; Budget allocations
(define-map budget-allocations
  uint ;; allocation-id
  {
    proposal-id: uint,
    category: (string-ascii 20),
    allocated-amount: uint,
    spent-amount: uint,
    allocation-date: uint,
    expiry-date: uint,
    responsible-party: principal
  }
)

;; Admin functions
(define-public (set-admin (new-admin principal))
  (begin
    (asserts! (is-eq tx-sender (var-get dao-admin)) ERR_NOT_AUTHORIZED)
    (var-set dao-admin new-admin)
    (ok true)
  )
)

;; Member management functions
(define-public (join-dao
  (initial-tokens uint)
  (member-type (string-ascii 20))
)
  (begin
    (asserts! (>= initial-tokens u10) ERR_INSUFFICIENT_TOKENS)
    (asserts! (is-none (map-get? dao-members tx-sender)) ERR_NOT_AUTHORIZED)
    
    (map-set dao-members tx-sender {
      refuge-tokens: initial-tokens,
      reputation-score: u50,
      member-since: burn-block-height,
      is-active: true,
      total-votes-cast: u0,
      proposals-created: u0,
      member-type: member-type
    })
    
    (var-set active-members (+ (var-get active-members) u1))
    (ok true)
  )
)

(define-public (update-member-tokens (member principal) (new-tokens uint))
  (let (
    (member-info (unwrap! (map-get? dao-members member) ERR_NOT_MEMBER))
  )
    (begin
      (asserts! (or (is-eq tx-sender (var-get dao-admin)) (is-eq tx-sender member)) ERR_NOT_AUTHORIZED)
      
      (map-set dao-members member (merge member-info {
        refuge-tokens: new-tokens
      }))
      
      (ok new-tokens)
    )
  )
)

;; Donation system
(define-public (donate-funds
  (amount uint)
  (purpose (optional (string-ascii 100)))
  (tax-deductible bool)
)
  (let (
    (donation-id (+ (var-get total-donations) u1))
  )
    (begin
      (asserts! (> amount u0) ERR_INVALID_THRESHOLD)
      
      ;; Transfer funds to treasury
      (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
      
      ;; Record donation
      (map-set donations donation-id {
        donor: tx-sender,
        amount: amount,
        donation-date: burn-block-height,
        purpose: purpose,
        is-recurring: false,
        tax-deductible: tax-deductible
      })
      
      ;; Update treasury and totals
      (var-set treasury-balance (+ (var-get treasury-balance) amount))
      (var-set total-donations donation-id)
      
      ;; Award reputation tokens to donor
      (unwrap! (award-reputation-tokens tx-sender (/ amount u100)) ERR_NOT_MEMBER) ;; 1% of donation as tokens
      
      (ok donation-id)
    )
  )
)

;; Proposal creation and management
(define-public (create-proposal
  (title (string-ascii 100))
  (description (string-ascii 500))
  (category (string-ascii 20))
  (budget-impact uint)
  (voting-period uint)
  (execution-delay uint)
  (beneficiary-impact (optional uint))
)
  (let (
    (proposal-id (+ (var-get total-proposals) u1))
    (member-info (unwrap! (map-get? dao-members tx-sender) ERR_NOT_MEMBER))
  )
    (begin
      (asserts! (get is-active member-info) ERR_NOT_AUTHORIZED)
      (asserts! (>= (get refuge-tokens member-info) MIN_PROPOSAL_THRESHOLD) ERR_INSUFFICIENT_TOKENS)
      
      ;; Validate proposal parameters
      (asserts! (<= voting-period MAX_VOTING_PERIOD) ERR_INVALID_THRESHOLD)
      (asserts! (>= execution-delay MIN_EXECUTION_DELAY) ERR_INVALID_THRESHOLD)
      
      ;; Emergency proposals have shorter voting periods
      (let (
        (final-voting-period (if (is-eq category CATEGORY_EMERGENCY) EMERGENCY_VOTING_PERIOD voting-period))
      )
        (map-set proposals proposal-id {
          creator: tx-sender,
          title: title,
          description: description,
          category: category,
          budget-impact: budget-impact,
          votes-for: u0,
          votes-against: u0,
          total-votes: u0,
          status: STATUS_ACTIVE,
          created-at: burn-block-height,
          voting-ends: (+ burn-block-height final-voting-period),
          execution-delay: execution-delay,
          executed-at: none,
          beneficiary-impact: beneficiary-impact
        })
      )
      
      ;; Update member statistics
      (map-set dao-members tx-sender (merge member-info {
        proposals-created: (+ (get proposals-created member-info) u1)
      }))
      
      (var-set total-proposals proposal-id)
      (ok proposal-id)
    )
  )
)

;; Voting functions
(define-public (vote-proposal
  (proposal-id uint)
  (support bool)
  (justification (optional (string-ascii 200)))
)
  (let (
    (proposal (unwrap! (map-get? proposals proposal-id) ERR_PROPOSAL_NOT_FOUND))
    (member-info (unwrap! (map-get? dao-members tx-sender) ERR_NOT_MEMBER))
    (existing-vote (map-get? votes {proposal-id: proposal-id, voter: tx-sender}))
    (token-weight (get refuge-tokens member-info))
  )
    (begin
      (asserts! (get is-active member-info) ERR_NOT_AUTHORIZED)
      (asserts! (> token-weight u0) ERR_INSUFFICIENT_TOKENS)
      (asserts! (is-none existing-vote) ERR_ALREADY_VOTED)
      (asserts! (<= burn-block-height (get voting-ends proposal)) ERR_VOTING_PERIOD_ENDED)
      (asserts! (is-eq (get status proposal) STATUS_ACTIVE) ERR_VOTING_PERIOD_ENDED)
      
      ;; Record vote
      (map-set votes {proposal-id: proposal-id, voter: tx-sender} {
        support: support,
        token-weight: token-weight,
        voted-at: burn-block-height,
        justification: justification
      })
      
      ;; Update proposal vote counts
      (map-set proposals proposal-id (merge proposal {
        votes-for: (if support (+ (get votes-for proposal) token-weight) (get votes-for proposal)),
        votes-against: (if support (get votes-against proposal) (+ (get votes-against proposal) token-weight)),
        total-votes: (+ (get total-votes proposal) token-weight)
      }))
      
      ;; Update member voting history
      (map-set dao-members tx-sender (merge member-info {
        total-votes-cast: (+ (get total-votes-cast member-info) u1)
      }))
      
      (ok true)
    )
  )
)

;; Finalize proposal voting
(define-public (finalize-proposal (proposal-id uint))
  (let (
    (proposal (unwrap! (map-get? proposals proposal-id) ERR_PROPOSAL_NOT_FOUND))
    (votes-for (get votes-for proposal))
    (total-tokens (var-get total-refuge-tokens))
    (threshold-met (>= (* votes-for u100) (* total-tokens VOTING_THRESHOLD)))
  )
    (begin
      (asserts! (> burn-block-height (get voting-ends proposal)) ERR_VOTING_PERIOD_ACTIVE)
      (asserts! (is-eq (get status proposal) STATUS_ACTIVE) ERR_ALREADY_EXECUTED)
      
      (map-set proposals proposal-id (merge proposal {
        status: (if threshold-met STATUS_PASSED STATUS_FAILED)
      }))
      
      (ok threshold-met)
    )
  )
)

;; Execute approved proposals
(define-public (execute-proposal (proposal-id uint))
  (let (
    (proposal (unwrap! (map-get? proposals proposal-id) ERR_PROPOSAL_NOT_FOUND))
  )
    (begin
      (asserts! (is-eq (get status proposal) STATUS_PASSED) ERR_PROPOSAL_NOT_APPROVED)
      (asserts! (> burn-block-height (+ (get voting-ends proposal) (get execution-delay proposal))) ERR_EXECUTION_DELAY_NOT_MET)
      (asserts! (is-none (get executed-at proposal)) ERR_ALREADY_EXECUTED)
      
      ;; Execute based on category
      (if (is-eq (get category proposal) CATEGORY_BUDGET)
        (unwrap! (execute-budget-proposal proposal-id proposal) ERR_NOT_AUTHORIZED)
        (if (is-eq (get category proposal) CATEGORY_EMERGENCY)
          (unwrap! (execute-emergency-proposal proposal-id proposal) ERR_NOT_AUTHORIZED)
          (if (is-eq (get category proposal) CATEGORY_PARTNERSHIP)
            (unwrap! (execute-partnership-proposal proposal-id proposal) ERR_NOT_AUTHORIZED)
            (unwrap! (execute-policy-proposal proposal-id proposal) ERR_NOT_AUTHORIZED)
          )
        )
      )
      
      (map-set proposals proposal-id (merge proposal {
        status: STATUS_EXECUTED,
        executed-at: (some burn-block-height)
      }))
      
      (ok true)
    )
  )
)

;; Budget allocation system
(define-public (allocate-budget
  (proposal-id uint)
  (category (string-ascii 20))
  (amount uint)
  (expiry-days uint)
  (responsible-party principal)
)
  (let (
    (allocation-id proposal-id) ;; Use proposal-id as allocation-id for simplicity
    (proposal (unwrap! (map-get? proposals proposal-id) ERR_PROPOSAL_NOT_FOUND))
  )
    (begin
      (asserts! (is-eq (get status proposal) STATUS_EXECUTED) ERR_PROPOSAL_NOT_APPROVED)
      (asserts! (>= (var-get treasury-balance) amount) ERR_INSUFFICIENT_TREASURY_FUNDS)
      (asserts! (or (is-eq tx-sender (var-get dao-admin))
                    (is-eq tx-sender (get creator proposal))) ERR_NOT_AUTHORIZED)
      
      (map-set budget-allocations allocation-id {
        proposal-id: proposal-id,
        category: category,
        allocated-amount: amount,
        spent-amount: u0,
        allocation-date: burn-block-height,
        expiry-date: (+ burn-block-height (* expiry-days u144)), ;; ~1 day per 144 blocks
        responsible-party: responsible-party
      })
      
      ;; Reduce treasury balance
      (var-set treasury-balance (- (var-get treasury-balance) amount))
      
      (ok allocation-id)
    )
  )
)

;; Read-only functions

;; Get proposal details
(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals proposal-id)
)

;; Get member information
(define-read-only (get-member-info (member principal))
  (map-get? dao-members member)
)

;; Get vote details
(define-read-only (get-vote (proposal-id uint) (voter principal))
  (map-get? votes {proposal-id: proposal-id, voter: voter})
)

;; Get donation details
(define-read-only (get-donation (donation-id uint))
  (map-get? donations donation-id)
)

;; Get budget allocation
(define-read-only (get-budget-allocation (allocation-id uint))
  (map-get? budget-allocations allocation-id)
)

;; Get treasury statistics
(define-read-only (get-treasury-stats)
  {
    treasury-balance: (var-get treasury-balance),
    total-donations: (var-get total-donations),
    active-members: (var-get active-members),
    total-proposals: (var-get total-proposals)
  }
)

;; Check if voting period is active
(define-read-only (is-voting-active (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal (and (<= burn-block-height (get voting-ends proposal))
                  (is-eq (get status proposal) STATUS_ACTIVE))
    false
  )
)

;; Private helper functions

(define-private (award-reputation-tokens (member principal) (tokens uint))
  (match (map-get? dao-members member)
    member-info 
      (begin
        (map-set dao-members member (merge member-info {
          refuge-tokens: (+ (get refuge-tokens member-info) tokens)
        }))
        (ok tokens)
      )
    (err ERR_NOT_MEMBER)
  )
)

(define-private (execute-budget-proposal (proposal-id uint) (proposal {creator: principal, title: (string-ascii 100), description: (string-ascii 500), category: (string-ascii 20), budget-impact: uint, votes-for: uint, votes-against: uint, total-votes: uint, status: (string-ascii 20), created-at: uint, voting-ends: uint, execution-delay: uint, executed-at: (optional uint), beneficiary-impact: (optional uint)}))
  (begin
    ;; Budget proposals allocate treasury funds
    (asserts! (>= (var-get treasury-balance) (get budget-impact proposal)) ERR_INSUFFICIENT_TREASURY_FUNDS)
    (ok true)
  )
)

(define-private (execute-emergency-proposal (proposal-id uint) (proposal {creator: principal, title: (string-ascii 100), description: (string-ascii 500), category: (string-ascii 20), budget-impact: uint, votes-for: uint, votes-against: uint, total-votes: uint, status: (string-ascii 20), created-at: uint, voting-ends: uint, execution-delay: uint, executed-at: (optional uint), beneficiary-impact: (optional uint)}))
  (begin
    ;; Emergency proposals can access reserve funds
    (ok true)
  )
)

(define-private (execute-partnership-proposal (proposal-id uint) (proposal {creator: principal, title: (string-ascii 100), description: (string-ascii 500), category: (string-ascii 20), budget-impact: uint, votes-for: uint, votes-against: uint, total-votes: uint, status: (string-ascii 20), created-at: uint, voting-ends: uint, execution-delay: uint, executed-at: (optional uint), beneficiary-impact: (optional uint)}))
  (begin
    ;; Partnership proposals establish new relationships
    (ok true)
  )
)

(define-private (execute-policy-proposal (proposal-id uint) (proposal {creator: principal, title: (string-ascii 100), description: (string-ascii 500), category: (string-ascii 20), budget-impact: uint, votes-for: uint, votes-against: uint, total-votes: uint, status: (string-ascii 20), created-at: uint, voting-ends: uint, execution-delay: uint, executed-at: (optional uint), beneficiary-impact: (optional uint)}))
  (begin
    ;; Policy proposals update platform parameters
    (ok true)
  )
)

;; title: dao-governance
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

