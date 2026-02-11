;; StartDAO - Micro-Business Incubation DAO
;; A decentralized autonomous organization for funding startups through milestone-based releases

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-member (err u101))
(define-constant err-insufficient-funds (err u102))
(define-constant err-invalid-proposal (err u103))
(define-constant err-already-voted (err u104))
(define-constant err-proposal-not-active (err u105))
(define-constant err-milestone-not-found (err u106))
(define-constant err-milestone-already-completed (err u107))
(define-constant err-insufficient-verifications (err u108))
(define-constant err-already-verified (err u109))
(define-constant err-voting-period-ended (err u110))
(define-constant err-proposal-not-approved (err u111))
(define-constant err-minimum-contribution (err u112))
(define-constant err-unauthorized (err u113))

;; Minimum contribution to join DAO (100 STX)
(define-constant min-contribution u10000000)

;; Voting period in blocks (approximately 7 days)
(define-constant voting-period u1008)

;; Required verifications for milestone completion
(define-constant required-verifications u3)

;; Data Variables
(define-data-var proposal-counter uint u0)
(define-data-var milestone-counter uint u0)
(define-data-var dao-treasury uint u0)
(define-data-var total-voting-power uint u0)
(define-data-var contract-paused bool false)

;; Data Maps
(define-map dao-members principal {
  voting-power: uint,
  contribution: uint,
  joined-at: uint
})

(define-map proposals uint {
  proposer: principal,
  title: (string-utf8 100),
  description: (string-utf8 500),
  funding-amount: uint,
  status: (string-ascii 20),
  votes-for: uint,
  votes-against: uint,
  created-at: uint,
  voting-ends-at: uint,
  milestone-count: uint,
  funds-released: uint
})

(define-map proposal-votes { proposal-id: uint, voter: principal } bool)

(define-map milestones { proposal-id: uint, milestone-id: uint } {
  description: (string-utf8 200),
  funding-amount: uint,
  completed: bool,
  verified: bool,
  verifications: uint,
  created-at: uint
})

(define-map milestone-verifications { proposal-id: uint, milestone-id: uint, verifier: principal } bool)

(define-map milestone-proofs { proposal-id: uint, milestone-id: uint } (string-utf8 300))

;; Read-only functions
(define-read-only (get-dao-member (member principal))
  (map-get? dao-members member)
)

(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals proposal-id)
)

(define-read-only (get-milestone (proposal-id uint) (milestone-id uint))
  (map-get? milestones { proposal-id: proposal-id, milestone-id: milestone-id })
)

(define-read-only (get-milestone-proof (proposal-id uint) (milestone-id uint))
  (map-get? milestone-proofs { proposal-id: proposal-id, milestone-id: milestone-id })
)

(define-read-only (has-voted (proposal-id uint) (voter principal))
  (is-some (map-get? proposal-votes { proposal-id: proposal-id, voter: voter }))
)

(define-read-only (has-verified-milestone (proposal-id uint) (milestone-id uint) (verifier principal))
  (is-some (map-get? milestone-verifications { proposal-id: proposal-id, milestone-id: milestone-id, verifier: verifier }))
)

(define-read-only (get-dao-treasury)
  (var-get dao-treasury)
)

(define-read-only (get-total-voting-power)
  (var-get total-voting-power)
)

(define-read-only (get-proposal-count)
  (var-get proposal-counter)
)

(define-read-only (is-contract-paused)
  (var-get contract-paused)
)

;; Private functions
(define-private (is-dao-member (member principal))
  (is-some (map-get? dao-members member))
)

(define-private (get-member-voting-power (member principal))
  (default-to u0 (get voting-power (map-get? dao-members member)))
)

(define-private (calculate-quorum)
  (/ (* (var-get total-voting-power) u25) u100)
)

(define-private (is-proposal-approved (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal (let (
      (total-votes (+ (get votes-for proposal) (get votes-against proposal)))
      (quorum (calculate-quorum))
    )
      (and 
        (>= total-votes quorum)
        (> (get votes-for proposal) (get votes-against proposal))
      )
    )
    false
  )
)

;; Public functions
(define-public (join-dao)
  (let (
    (contribution (stx-get-balance tx-sender))
  )
    (asserts! (not (var-get contract-paused)) (err u114))
    (asserts! (>= contribution min-contribution) err-minimum-contribution)
    (asserts! (not (is-dao-member tx-sender)) (err u115))
    
    (try! (stx-transfer? contribution tx-sender (as-contract tx-sender)))
    
    (map-set dao-members tx-sender {
      voting-power: contribution,
      contribution: contribution,
      joined-at: stacks-block-height
    })
    
    (var-set dao-treasury (+ (var-get dao-treasury) contribution))
    (var-set total-voting-power (+ (var-get total-voting-power) contribution))
    
    (ok true)
  )
)

(define-public (contribute-funds (amount uint))
  (begin
    (asserts! (not (var-get contract-paused)) (err u114))
    (asserts! (is-dao-member tx-sender) err-not-member)
    (asserts! (> amount u0) (err u116))
    
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    (match (map-get? dao-members tx-sender)
      member (let (
        (new-contribution (+ (get contribution member) amount))
        (new-voting-power (+ (get voting-power member) amount))
      )
        (map-set dao-members tx-sender 
          (merge member {
            contribution: new-contribution,
            voting-power: new-voting-power
          })
        )
        (var-set dao-treasury (+ (var-get dao-treasury) amount))
        (var-set total-voting-power (+ (var-get total-voting-power) amount))
        (ok true)
      )
      err-not-member
    )
  )
)

(define-public (submit-proposal (title (string-utf8 100)) (description (string-utf8 500)) (funding-amount uint))
  (let (
    (proposal-id (+ (var-get proposal-counter) u1))
    (voting-ends (+ stacks-block-height voting-period))
  )
    (asserts! (not (var-get contract-paused)) (err u114))
    (asserts! (is-dao-member tx-sender) err-not-member)
    (asserts! (> funding-amount u0) (err u117))
    (asserts! (<= funding-amount (var-get dao-treasury)) err-insufficient-funds)
    
    (map-set proposals proposal-id {
      proposer: tx-sender,
      title: title,
      description: description,
      funding-amount: funding-amount,
      status: "voting",
      votes-for: u0,
      votes-against: u0,
      created-at: stacks-block-height,
      voting-ends-at: voting-ends,
      milestone-count: u0,
      funds-released: u0
    })
    
    (var-set proposal-counter proposal-id)
    (ok proposal-id)
  )
)

(define-public (vote-on-proposal (proposal-id uint) (vote-for bool))
  (let (
    (voter-power (get-member-voting-power tx-sender))
  )
    (asserts! (not (var-get contract-paused)) (err u114))
    (asserts! (is-dao-member tx-sender) err-not-member)
    (asserts! (not (has-voted proposal-id tx-sender)) err-already-voted)
    
    (match (map-get? proposals proposal-id)
      proposal (begin
        (asserts! (is-eq (get status proposal) "voting") err-proposal-not-active)
        (asserts! (<= stacks-block-height (get voting-ends-at proposal)) err-voting-period-ended)
        
        (map-set proposal-votes { proposal-id: proposal-id, voter: tx-sender } vote-for)
        
        (if vote-for
          (map-set proposals proposal-id 
            (merge proposal { votes-for: (+ (get votes-for proposal) voter-power) })
          )
          (map-set proposals proposal-id 
            (merge proposal { votes-against: (+ (get votes-against proposal) voter-power) })
          )
        )
        (ok true)
      )
      err-invalid-proposal
    )
  )
)

(define-public (finalize-proposal (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal (begin
      (asserts! (not (var-get contract-paused)) (err u114))
      (asserts! (is-eq (get status proposal) "voting") err-proposal-not-active)
      (asserts! (> stacks-block-height (get voting-ends-at proposal)) (err u118))
      
      (if (is-proposal-approved proposal-id)
        (begin
          (map-set proposals proposal-id (merge proposal { status: "approved" }))
          (ok "approved")
        )
        (begin
          (map-set proposals proposal-id (merge proposal { status: "rejected" }))
          (ok "rejected")
        )
      )
    )
    err-invalid-proposal
  )
)

(define-public (create-milestone (proposal-id uint) (description (string-utf8 200)) (funding-amount uint))
  (match (map-get? proposals proposal-id)
    proposal (let (
      (milestone-id (+ (get milestone-count proposal) u1))
    )
      (asserts! (not (var-get contract-paused)) (err u114))
      (asserts! (is-eq tx-sender (get proposer proposal)) err-unauthorized)
      (asserts! (is-eq (get status proposal) "approved") err-proposal-not-approved)
      (asserts! (> funding-amount u0) (err u117))
      
      (map-set milestones { proposal-id: proposal-id, milestone-id: milestone-id } {
        description: description,
        funding-amount: funding-amount,
        completed: false,
        verified: false,
        verifications: u0,
        created-at: stacks-block-height
      })
      
      (map-set proposals proposal-id 
        (merge proposal { milestone-count: milestone-id })
      )
      
      (ok milestone-id)
    )
    err-invalid-proposal
  )
)

(define-public (submit-milestone-proof (proposal-id uint) (milestone-id uint) (proof (string-utf8 300)))
  (match (map-get? proposals proposal-id)
    proposal (begin
      (asserts! (not (var-get contract-paused)) (err u114))
      (asserts! (is-eq tx-sender (get proposer proposal)) err-unauthorized)
      
      (match (map-get? milestones { proposal-id: proposal-id, milestone-id: milestone-id })
        milestone (begin
          (asserts! (not (get completed milestone)) err-milestone-already-completed)
          
          (map-set milestone-proofs { proposal-id: proposal-id, milestone-id: milestone-id } proof)
          (map-set milestones { proposal-id: proposal-id, milestone-id: milestone-id }
            (merge milestone { completed: true })
          )
          
          (ok true)
        )
        err-milestone-not-found
      )
    )
    err-invalid-proposal
  )
)

(define-public (verify-milestone (proposal-id uint) (milestone-id uint))
  (begin
    (asserts! (not (var-get contract-paused)) (err u114))
    (asserts! (is-dao-member tx-sender) err-not-member)
    (asserts! (not (has-verified-milestone proposal-id milestone-id tx-sender)) err-already-verified)
    
    (match (map-get? milestones { proposal-id: proposal-id, milestone-id: milestone-id })
      milestone (begin
        (asserts! (get completed milestone) (err u119))
        (asserts! (not (get verified milestone)) (err u120))
        
        (map-set milestone-verifications 
          { proposal-id: proposal-id, milestone-id: milestone-id, verifier: tx-sender } 
          true
        )
        
        (let (
          (new-verifications (+ (get verifications milestone) u1))
        )
          (map-set milestones { proposal-id: proposal-id, milestone-id: milestone-id }
            (merge milestone { verifications: new-verifications })
          )
          
          (if (>= new-verifications required-verifications)
            (begin
              (map-set milestones { proposal-id: proposal-id, milestone-id: milestone-id }
                (merge milestone { verified: true, verifications: new-verifications })
              )
              (try! (release-milestone-funds proposal-id milestone-id))
              (ok "milestone-verified-and-funded")
            )
            (ok "verification-recorded")
          )
        )
      )
      err-milestone-not-found
    )
  )
)

(define-public (release-milestone-funds (proposal-id uint) (milestone-id uint))
  (match (map-get? proposals proposal-id)
    proposal (match (map-get? milestones { proposal-id: proposal-id, milestone-id: milestone-id })
      milestone (begin
        (asserts! (not (var-get contract-paused)) (err u114))
        (asserts! (get verified milestone) err-insufficient-verifications)
        
        (let (
          (funding-amount (get funding-amount milestone))
          (new-funds-released (+ (get funds-released proposal) funding-amount))
        )
          (try! (as-contract (stx-transfer? funding-amount tx-sender (get proposer proposal))))
          
          (map-set proposals proposal-id 
            (merge proposal { funds-released: new-funds-released })
          )
          
          (var-set dao-treasury (- (var-get dao-treasury) funding-amount))
          (ok funding-amount)
        )
      )
      err-milestone-not-found
    )
    err-invalid-proposal
  )
)

;; Emergency functions (owner only)
(define-public (pause-contract)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set contract-paused true)
    (ok true)
  )
)

(define-public (unpause-contract)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set contract-paused false)
    (ok true)
  )
)

(define-public (emergency-withdraw (amount uint) (recipient principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (var-get contract-paused) (err u121))
    (try! (as-contract (stx-transfer? amount tx-sender recipient)))
    (ok true)
  )
)

;; title: start-dao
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

