;; Insurance Pool Contract
;; Handle premium collection, risk assessment, claim validation, and automated payouts

;; Constants
(define-constant ERR-NOT-AUTHORIZED (err u3001))
(define-constant ERR-POOL-NOT-FOUND (err u3002))
(define-constant ERR-INSUFFICIENT-FUNDS (err u3003))
(define-constant ERR-INVALID-AMOUNT (err u3004))
(define-constant ERR-CLAIM-NOT-FOUND (err u3005))
(define-constant ERR-CLAIM-ALREADY-PROCESSED (err u3006))
(define-constant ERR-NOT-POOL-MEMBER (err u3007))
(define-constant ERR-POOL-ALREADY-EXISTS (err u3008))
(define-constant ERR-INSUFFICIENT-PREMIUM (err u3009))
(define-constant ERR-CLAIM-PERIOD-EXPIRED (err u3010))
(define-constant ERR-INVALID-COVERAGE-TYPE (err u3011))
(define-constant ERR-POOL-INACTIVE (err u3012))

;; Coverage Types
(define-constant COVERAGE-TRAVEL u1)
(define-constant COVERAGE-CROP u2)
(define-constant COVERAGE-CYBER u3)
(define-constant COVERAGE-DEVICE u4)
(define-constant COVERAGE-EVENT u5)
(define-constant COVERAGE-HEALTH u6)
(define-constant COVERAGE-PROPERTY u7)

;; Claim Status
(define-constant CLAIM-PENDING u1)
(define-constant CLAIM-APPROVED u2)
(define-constant CLAIM-REJECTED u3)
(define-constant CLAIM-DISPUTED u4)

;; Data Variables
(define-data-var next-pool-id uint u1)
(define-data-var next-claim-id uint u1)
(define-data-var contract-owner principal tx-sender)
(define-data-var platform-fee-rate uint u300) ;; 3% platform fee (300 basis points)
(define-data-var total-claims-processed uint u0)
(define-data-var total-payouts-made uint u0)

;; Insurance Pool Structure
(define-map insurance-pools
    { pool-id: uint }
    {
        pool-creator: principal,
        pool-name: (string-ascii 256),
        coverage-type: uint,
        premium-rate: uint,
        coverage-amount: uint,
        pool-balance: uint,
        total-members: uint,
        is-active: bool,
        created-at: uint,
        claim-period-days: uint
    }
)

;; Pool Membership
(define-map pool-memberships
    { member: principal, pool-id: uint }
    {
        premium-paid: uint,
        coverage-start: uint,
        coverage-end: uint,
        is-active: bool,
        claims-made: uint
    }
)

;; Insurance Claims
(define-map insurance-claims
    { claim-id: uint }
    {
        claimant: principal,
        pool-id: uint,
        claim-amount: uint,
        claim-description: (string-ascii 512),
        claim-status: uint,
        submitted-at: uint,
        processed-at: (optional uint),
        processed-by: (optional principal),
        payout-amount: uint
    }
)

;; Claim Votes
(define-map claim-votes
    { claim-id: uint, voter: principal }
    {
        vote: bool,
        voted-at: uint
    }
)

;; Pool Statistics
(define-map pool-stats
    { pool-id: uint }
    {
        total-premiums-collected: uint,
        total-claims-submitted: uint,
        total-claims-approved: uint,
        total-payouts: uint,
        loss-ratio: uint
    }
)

;; Member Statistics
(define-map member-stats
    { member: principal }
    {
        total-pools-joined: uint,
        total-premiums-paid: uint,
        total-claims-made: uint,
        total-payouts-received: uint
    }
)

;; Risk Assessment Data
(define-map risk-factors
    { pool-id: uint, member: principal }
    {
        risk-score: uint,
        base-premium: uint,
        adjusted-premium: uint,
        assessment-date: uint
    }
)

;; Public Functions

;; Create a new insurance pool
(define-public (create-pool (pool-name (string-ascii 256)) (coverage-type uint) (premium-rate uint) (coverage-amount uint) (claim-period-days uint))
    (let 
        (
            (pool-id (var-get next-pool-id))
        )
        (asserts! (> premium-rate u0) ERR-INVALID-AMOUNT)
        (asserts! (> coverage-amount u0) ERR-INVALID-AMOUNT)
        (asserts! (<= coverage-type u7) ERR-INVALID-COVERAGE-TYPE)
        (asserts! (> claim-period-days u0) ERR-INVALID-AMOUNT)
        
        ;; Create pool record
        (map-set insurance-pools
            { pool-id: pool-id }
            {
                pool-creator: tx-sender,
                pool-name: pool-name,
                coverage-type: coverage-type,
                premium-rate: premium-rate,
                coverage-amount: coverage-amount,
                pool-balance: u0,
                total-members: u0,
                is-active: true,
                created-at: block-height,
                claim-period-days: claim-period-days
            }
        )
        
        ;; Initialize pool stats
        (map-set pool-stats
            { pool-id: pool-id }
            {
                total-premiums-collected: u0,
                total-claims-submitted: u0,
                total-claims-approved: u0,
                total-payouts: u0,
                loss-ratio: u0
            }
        )
        
        ;; Increment pool counter
        (var-set next-pool-id (+ pool-id u1))
        
        (ok pool-id)
    )
)

;; Join an insurance pool by paying premium
(define-public (join-pool (pool-id uint) (premium-amount uint))
    (let
        (
            (pool-data (unwrap! (map-get? insurance-pools { pool-id: pool-id }) ERR-POOL-NOT-FOUND))
            (existing-membership (map-get? pool-memberships { member: tx-sender, pool-id: pool-id }))
            (pool-stats-data (default-to 
                { total-premiums-collected: u0, total-claims-submitted: u0, total-claims-approved: u0, total-payouts: u0, loss-ratio: u0 } 
                (map-get? pool-stats { pool-id: pool-id })))
            (member-stats-data (default-to 
                { total-pools-joined: u0, total-premiums-paid: u0, total-claims-made: u0, total-payouts-received: u0 } 
                (map-get? member-stats { member: tx-sender })))
            (coverage-duration (* (get claim-period-days pool-data) u144)) ;; Convert days to blocks (assuming 10min blocks)
        )
        (asserts! (get is-active pool-data) ERR-POOL-INACTIVE)
        (asserts! (>= premium-amount (get premium-rate pool-data)) ERR-INSUFFICIENT-PREMIUM)
        (asserts! (is-none existing-membership) ERR-POOL-ALREADY-EXISTS)
        
        ;; Create membership record
        (map-set pool-memberships
            { member: tx-sender, pool-id: pool-id }
            {
                premium-paid: premium-amount,
                coverage-start: block-height,
                coverage-end: (+ block-height coverage-duration),
                is-active: true,
                claims-made: u0
            }
        )
        
        ;; Update pool balance and member count
        (map-set insurance-pools
            { pool-id: pool-id }
            (merge pool-data {
                pool-balance: (+ (get pool-balance pool-data) premium-amount),
                total-members: (+ (get total-members pool-data) u1)
            })
        )
        
        ;; Update pool statistics
        (map-set pool-stats
            { pool-id: pool-id }
            (merge pool-stats-data { total-premiums-collected: (+ (get total-premiums-collected pool-stats-data) premium-amount) })
        )
        
        ;; Update member statistics
        (map-set member-stats
            { member: tx-sender }
            (merge member-stats-data {
                total-pools-joined: (+ (get total-pools-joined member-stats-data) u1),
                total-premiums-paid: (+ (get total-premiums-paid member-stats-data) premium-amount)
            })
        )
        
        (ok true)
    )
)

;; Submit an insurance claim
(define-public (submit-claim (pool-id uint) (claim-amount uint) (claim-description (string-ascii 512)))
    (let
        (
            (pool-data (unwrap! (map-get? insurance-pools { pool-id: pool-id }) ERR-POOL-NOT-FOUND))
            (membership (unwrap! (map-get? pool-memberships { member: tx-sender, pool-id: pool-id }) ERR-NOT-POOL-MEMBER))
            (claim-id (var-get next-claim-id))
            (pool-stats-data (default-to 
                { total-premiums-collected: u0, total-claims-submitted: u0, total-claims-approved: u0, total-payouts: u0, loss-ratio: u0 } 
                (map-get? pool-stats { pool-id: pool-id })))
        )
        (asserts! (get is-active membership) ERR-NOT-POOL-MEMBER)
        (asserts! (>= block-height (get coverage-start membership)) ERR-CLAIM-PERIOD-EXPIRED)
        (asserts! (<= block-height (get coverage-end membership)) ERR-CLAIM-PERIOD-EXPIRED)
        (asserts! (> claim-amount u0) ERR-INVALID-AMOUNT)
        (asserts! (<= claim-amount (get coverage-amount pool-data)) ERR-INVALID-AMOUNT)
        
        ;; Create claim record
        (map-set insurance-claims
            { claim-id: claim-id }
            {
                claimant: tx-sender,
                pool-id: pool-id,
                claim-amount: claim-amount,
                claim-description: claim-description,
                claim-status: CLAIM-PENDING,
                submitted-at: block-height,
                processed-at: none,
                processed-by: none,
                payout-amount: u0
            }
        )
        
        ;; Update membership
        (map-set pool-memberships
            { member: tx-sender, pool-id: pool-id }
            (merge membership { claims-made: (+ (get claims-made membership) u1) })
        )
        
        ;; Update pool stats
        (map-set pool-stats
            { pool-id: pool-id }
            (merge pool-stats-data { total-claims-submitted: (+ (get total-claims-submitted pool-stats-data) u1) })
        )
        
        ;; Increment claim counter
        (var-set next-claim-id (+ claim-id u1))
        
        (ok claim-id)
    )
)

;; Process and approve a claim (automated for small claims)
(define-public (process-claim (claim-id uint) (approve bool))
    (let
        (
            (claim-data (unwrap! (map-get? insurance-claims { claim-id: claim-id }) ERR-CLAIM-NOT-FOUND))
            (pool-data (unwrap! (map-get? insurance-pools { pool-id: (get pool-id claim-data) }) ERR-POOL-NOT-FOUND))
            (pool-stats-data (default-to 
                { total-premiums-collected: u0, total-claims-submitted: u0, total-claims-approved: u0, total-payouts: u0, loss-ratio: u0 } 
                (map-get? pool-stats { pool-id: (get pool-id claim-data) })))
            (member-stats-data (default-to 
                { total-pools-joined: u0, total-premiums-paid: u0, total-claims-made: u0, total-payouts-received: u0 } 
                (map-get? member-stats { member: (get claimant claim-data) })))
            (platform-fee (/ (* (get claim-amount claim-data) (var-get platform-fee-rate)) u10000))
            (net-payout (- (get claim-amount claim-data) platform-fee))
        )
        (asserts! (is-eq (get claim-status claim-data) CLAIM-PENDING) ERR-CLAIM-ALREADY-PROCESSED)
        (asserts! (or (is-eq tx-sender (get pool-creator pool-data)) 
                     (is-eq tx-sender (var-get contract-owner))) ERR-NOT-AUTHORIZED)
        
        (if approve
            (begin
                ;; Check if pool has sufficient balance
                (asserts! (>= (get pool-balance pool-data) (get claim-amount claim-data)) ERR-INSUFFICIENT-FUNDS)
                
                ;; Update claim status to approved
                (map-set insurance-claims
                    { claim-id: claim-id }
                    (merge claim-data {
                        claim-status: CLAIM-APPROVED,
                        processed-at: (some block-height),
                        processed-by: (some tx-sender),
                        payout-amount: net-payout
                    })
                )
                
                ;; Update pool balance
                (map-set insurance-pools
                    { pool-id: (get pool-id claim-data) }
                    (merge pool-data { pool-balance: (- (get pool-balance pool-data) (get claim-amount claim-data)) })
                )
                
                ;; Update pool stats
                (map-set pool-stats
                    { pool-id: (get pool-id claim-data) }
                    (merge pool-stats-data {
                        total-claims-approved: (+ (get total-claims-approved pool-stats-data) u1),
                        total-payouts: (+ (get total-payouts pool-stats-data) net-payout)
                    })
                )
                
                ;; Update member stats
                (map-set member-stats
                    { member: (get claimant claim-data) }
                    (merge member-stats-data { total-payouts-received: (+ (get total-payouts-received member-stats-data) net-payout) })
                )
                
                ;; Update global counters
                (var-set total-claims-processed (+ (var-get total-claims-processed) u1))
                (var-set total-payouts-made (+ (var-get total-payouts-made) net-payout))
                
                (ok { approved: true, payout: net-payout, platform-fee: platform-fee })
            )
            (begin
                ;; Reject claim
                (map-set insurance-claims
                    { claim-id: claim-id }
                    (merge claim-data {
                        claim-status: CLAIM-REJECTED,
                        processed-at: (some block-height),
                        processed-by: (some tx-sender),
                        payout-amount: u0
                    })
                )
                
                (ok { approved: false, payout: u0, platform-fee: u0 })
            )
        )
    )
)

;; Vote on a disputed claim (community governance)
(define-public (vote-on-claim (claim-id uint) (vote bool))
    (let
        (
            (claim-data (unwrap! (map-get? insurance-claims { claim-id: claim-id }) ERR-CLAIM-NOT-FOUND))
            (membership (unwrap! (map-get? pool-memberships { member: tx-sender, pool-id: (get pool-id claim-data) }) ERR-NOT-POOL-MEMBER))
            (existing-vote (map-get? claim-votes { claim-id: claim-id, voter: tx-sender }))
        )
        (asserts! (is-eq (get claim-status claim-data) CLAIM-DISPUTED) ERR-CLAIM-ALREADY-PROCESSED)
        (asserts! (get is-active membership) ERR-NOT-POOL-MEMBER)
        (asserts! (is-none existing-vote) ERR-POOL-ALREADY-EXISTS)
        
        ;; Record vote
        (map-set claim-votes
            { claim-id: claim-id, voter: tx-sender }
            {
                vote: vote,
                voted-at: block-height
            }
        )
        
        (ok true)
    )
)

;; Calculate risk-adjusted premium
(define-public (calculate-premium (pool-id uint) (member principal) (base-amount uint))
    (let
        (
            (pool-data (unwrap! (map-get? insurance-pools { pool-id: pool-id }) ERR-POOL-NOT-FOUND))
            (member-stats-data (default-to 
                { total-pools-joined: u0, total-premiums-paid: u0, total-claims-made: u0, total-payouts-received: u0 } 
                (map-get? member-stats { member: member })))
            ;; Simple risk scoring based on claim history
            (risk-multiplier (if (> (get total-claims-made member-stats-data) u0)
                                (+ u100 (* (get total-claims-made member-stats-data) u10))
                                u100))
            (risk-score (/ (* base-amount risk-multiplier) u100))
            (adjusted-premium (if (> risk-score (get premium-rate pool-data)) risk-score (get premium-rate pool-data)))
        )
        (asserts! (or (is-eq tx-sender (get pool-creator pool-data)) 
                     (is-eq tx-sender (var-get contract-owner))) ERR-NOT-AUTHORIZED)
        
        ;; Store risk assessment
        (map-set risk-factors
            { pool-id: pool-id, member: member }
            {
                risk-score: risk-multiplier,
                base-premium: base-amount,
                adjusted-premium: adjusted-premium,
                assessment-date: block-height
            }
        )
        
        (ok adjusted-premium)
    )
)

;; Read-only functions

;; Get pool information
(define-read-only (get-pool-info (pool-id uint))
    (map-get? insurance-pools { pool-id: pool-id })
)

;; Get membership information
(define-read-only (get-membership (member principal) (pool-id uint))
    (map-get? pool-memberships { member: member, pool-id: pool-id })
)

;; Get claim information
(define-read-only (get-claim-info (claim-id uint))
    (map-get? insurance-claims { claim-id: claim-id })
)

;; Get pool statistics
(define-read-only (get-pool-stats (pool-id uint))
    (map-get? pool-stats { pool-id: pool-id })
)

;; Get member statistics
(define-read-only (get-member-stats (member principal))
    (map-get? member-stats { member: member })
)

;; Get risk assessment
(define-read-only (get-risk-assessment (pool-id uint) (member principal))
    (map-get? risk-factors { pool-id: pool-id, member: member })
)

;; Check if member has active coverage
(define-read-only (has-active-coverage (member principal) (pool-id uint))
    (match (map-get? pool-memberships { member: member, pool-id: pool-id })
        membership (and (get is-active membership)
                       (>= block-height (get coverage-start membership))
                       (<= block-height (get coverage-end membership)))
        false
    )
)

;; Calculate pool solvency ratio
(define-read-only (get-pool-solvency (pool-id uint))
    (let
        (
            (pool-data (map-get? insurance-pools { pool-id: pool-id }))
            (stats (map-get? pool-stats { pool-id: pool-id }))
        )
        (match pool-data
            pool-info
                (match stats
                    pool-statistics
                        (if (> (get total-payouts pool-statistics) u0)
                            (some (/ (* (get pool-balance pool-info) u10000) (get total-payouts pool-statistics)))
                            (some u10000)) ;; 100% if no payouts yet
                    none
                )
            none
        )
    )
)

;; Get platform statistics
(define-read-only (get-platform-stats)
    {
        total-pools: (- (var-get next-pool-id) u1),
        total-claims: (- (var-get next-claim-id) u1),
        total-claims-processed: (var-get total-claims-processed),
        total-payouts-made: (var-get total-payouts-made),
        platform-fee-rate: (var-get platform-fee-rate)
    }
)

;; Get contract owner
(define-read-only (get-contract-owner)
    (var-get contract-owner)
)
