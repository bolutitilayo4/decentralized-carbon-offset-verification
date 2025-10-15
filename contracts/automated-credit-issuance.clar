;; Automated Credit Issuance Contract
;; Issue carbon credits automatically based on verified data, calculate offset quantities,
;; manage credit vintages, handle credit retirement, and distribute project revenues

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u4000))
(define-constant ERR_CREDIT_NOT_FOUND (err u4001))
(define-constant ERR_INSUFFICIENT_CREDITS (err u4002))
(define-constant ERR_INVALID_VINTAGE (err u4003))
(define-constant ERR_CREDIT_RETIRED (err u4004))
(define-constant ERR_INVALID_AMOUNT (err u4005))
(define-constant MIN_CREDIT_AMOUNT u1)
(define-constant MAX_CREDIT_AMOUNT u1000000)
(define-constant CREDIT_VALIDITY_YEARS u5)
(define-constant REVENUE_SHARE_PERCENTAGE u10) ;; 10% platform fee

;; Data Variables
(define-data-var total-credits-issued uint u0)
(define-data-var total-credits-retired uint u0)
(define-data-var next-credit-id uint u1)
(define-data-var credit-issuance-enabled bool true)
(define-data-var platform-treasury uint u0)

;; Data Maps
(define-map carbon-credits
    { credit-id: uint }
    {
        project-id: uint,
        owner: principal,
        credit-amount: uint,
        vintage-year: uint,
        issuance-date: uint,
        expiry-date: uint,
        is-retired: bool,
        retirement-date: uint,
        credit-type: (string-ascii 32),
        verification-standard: (string-ascii 64)
    }
)

(define-map credit-transactions
    { transaction-id: uint }
    {
        credit-id: uint,
        from: principal,
        to: principal,
        amount: uint,
        transaction-type: (string-ascii 16),
        timestamp: uint,
        price: uint
    }
)

(define-map project-revenue
    { project-id: uint }
    {
        total-earned: uint,
        total-withdrawn: uint,
        credits-sold: uint,
        last-payout: uint
    }
)

(define-map credit-registry
    { vintage: uint, project-id: uint }
    {
        total-issued: uint,
        total-retired: uint,
        average-price: uint,
        last-updated: uint
    }
)

(define-map authorized-issuers principal bool)
(define-data-var next-transaction-id uint u1)

;; Private Functions
(define-private (is-authorized (user principal))
    (or (is-eq user CONTRACT_OWNER)
        (default-to false (map-get? authorized-issuers user)))
)

(define-private (calculate-expiry-date (vintage-year uint))
    (+ block-height (* CREDIT_VALIDITY_YEARS u52560)) ;; ~5 years in blocks
)

(define-private (calculate-platform-fee (amount uint))
    (/ (* amount REVENUE_SHARE_PERCENTAGE) u100)
)

(define-private (is-credit-valid (credit-id uint))
    (match (map-get? carbon-credits { credit-id: credit-id })
        credit-data (and (not (get is-retired credit-data)) 
                        (<= block-height (get expiry-date credit-data)))
        false
    )
)

;; Public Functions

;; Issue new carbon credits
(define-public (issue-credits
    (project-id uint)
    (recipient principal)
    (credit-amount uint)
    (vintage-year uint)
    (credit-type (string-ascii 32))
    (verification-standard (string-ascii 64))
)
    (begin
        (asserts! (is-authorized tx-sender) ERR_UNAUTHORIZED)
        (asserts! (var-get credit-issuance-enabled) ERR_UNAUTHORIZED)
        (asserts! (and (>= credit-amount MIN_CREDIT_AMOUNT) 
                      (<= credit-amount MAX_CREDIT_AMOUNT)) ERR_INVALID_AMOUNT)
        
        (let (
            (credit-id (var-get next-credit-id))
            (expiry-date (calculate-expiry-date vintage-year))
        )
        
        (map-set carbon-credits
            { credit-id: credit-id }
            {
                project-id: project-id,
                owner: recipient,
                credit-amount: credit-amount,
                vintage-year: vintage-year,
                issuance-date: block-height,
                expiry-date: expiry-date,
                is-retired: false,
                retirement-date: u0,
                credit-type: credit-type,
                verification-standard: verification-standard
            }
        )
        
        (let (
            (current-registry (default-to 
                { total-issued: u0, total-retired: u0, average-price: u0, last-updated: u0 }
                (map-get? credit-registry { vintage: vintage-year, project-id: project-id })))
        )
        (map-set credit-registry
            { vintage: vintage-year, project-id: project-id }
            (merge current-registry {
                total-issued: (+ (get total-issued current-registry) credit-amount),
                last-updated: block-height
            })
        ))
        
        (var-set next-credit-id (+ credit-id u1))
        (var-set total-credits-issued (+ (var-get total-credits-issued) credit-amount))
        (ok credit-id))
    )
)

;; Retire carbon credits
(define-public (retire-credits
    (credit-id uint)
    (retirement-reason (string-ascii 128))
)
    (begin
        (let (
            (credit-data (unwrap! (map-get? carbon-credits { credit-id: credit-id }) ERR_CREDIT_NOT_FOUND))
        )
        (asserts! (is-eq tx-sender (get owner credit-data)) ERR_UNAUTHORIZED)
        (asserts! (not (get is-retired credit-data)) ERR_CREDIT_RETIRED)
        (asserts! (is-credit-valid credit-id) ERR_INVALID_VINTAGE)
        
        (map-set carbon-credits
            { credit-id: credit-id }
            (merge credit-data {
                is-retired: true,
                retirement-date: block-height
            })
        )
        
        (let (
            (current-registry (unwrap! (map-get? credit-registry 
                { vintage: (get vintage-year credit-data), project-id: (get project-id credit-data) }) 
                ERR_CREDIT_NOT_FOUND))
        )
        (map-set credit-registry
            { vintage: (get vintage-year credit-data), project-id: (get project-id credit-data) }
            (merge current-registry {
                total-retired: (+ (get total-retired current-registry) (get credit-amount credit-data)),
                last-updated: block-height
            })
        ))
        
        (var-set total-credits-retired (+ (var-get total-credits-retired) (get credit-amount credit-data)))
        (ok true))
    )
)

;; Transfer credits between accounts
(define-public (transfer-credits
    (credit-id uint)
    (recipient principal)
    (price uint)
)
    (begin
        (let (
            (credit-data (unwrap! (map-get? carbon-credits { credit-id: credit-id }) ERR_CREDIT_NOT_FOUND))
            (transaction-id (var-get next-transaction-id))
        )
        (asserts! (is-eq tx-sender (get owner credit-data)) ERR_UNAUTHORIZED)
        (asserts! (is-credit-valid credit-id) ERR_INVALID_VINTAGE)
        
        (map-set carbon-credits
            { credit-id: credit-id }
            (merge credit-data { owner: recipient })
        )
        
        (map-set credit-transactions
            { transaction-id: transaction-id }
            {
                credit-id: credit-id,
                from: tx-sender,
                to: recipient,
                amount: (get credit-amount credit-data),
                transaction-type: "transfer",
                timestamp: block-height,
                price: price
            }
        )
        
        (var-set next-transaction-id (+ transaction-id u1))
        (ok transaction-id))
    )
)

;; Distribute project revenue
(define-public (distribute-revenue
    (project-id uint)
    (revenue-amount uint)
    (project-owner principal)
)
    (begin
        (asserts! (is-authorized tx-sender) ERR_UNAUTHORIZED)
        (asserts! (> revenue-amount u0) ERR_INVALID_AMOUNT)
        
        (let (
            (platform-fee (calculate-platform-fee revenue-amount))
            (project-share (- revenue-amount platform-fee))
            (current-revenue (default-to 
                { total-earned: u0, total-withdrawn: u0, credits-sold: u0, last-payout: u0 }
                (map-get? project-revenue { project-id: project-id })))
        )
        
        (map-set project-revenue
            { project-id: project-id }
            (merge current-revenue {
                total-earned: (+ (get total-earned current-revenue) project-share),
                last-payout: block-height
            })
        )
        
        (var-set platform-treasury (+ (var-get platform-treasury) platform-fee))
        (ok { project-share: project-share, platform-fee: platform-fee }))
    )
)

;; Administrative Functions
(define-public (add-issuer (issuer principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (map-set authorized-issuers issuer true)
        (ok true)
    )
)

(define-public (toggle-issuance (enabled bool))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (var-set credit-issuance-enabled enabled)
        (ok enabled)
    )
)

;; Read-only Functions
(define-read-only (get-credit-data (credit-id uint))
    (map-get? carbon-credits { credit-id: credit-id })
)

(define-read-only (get-transaction-data (transaction-id uint))
    (map-get? credit-transactions { transaction-id: transaction-id })
)

(define-read-only (get-project-revenue (project-id uint))
    (map-get? project-revenue { project-id: project-id })
)

(define-read-only (get-credit-registry (vintage uint) (project-id uint))
    (map-get? credit-registry { vintage: vintage, project-id: project-id })
)

(define-read-only (get-issuance-stats)
    {
        total-issued: (var-get total-credits-issued),
        total-retired: (var-get total-credits-retired),
        next-credit-id: (var-get next-credit-id),
        issuance-enabled: (var-get credit-issuance-enabled),
        platform-treasury: (var-get platform-treasury)
    }
)

(define-read-only (is-issuer-authorized (issuer principal))
    (default-to false (map-get? authorized-issuers issuer))
)
