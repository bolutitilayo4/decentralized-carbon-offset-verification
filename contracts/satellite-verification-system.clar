;; Satellite Verification System Contract
;; Verify carbon offset projects using satellite data, monitor forest coverage changes,
;; validate renewable energy generation, track carbon sequestration, and ensure project authenticity

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u3000))
(define-constant ERR_PROJECT_NOT_FOUND (err u3001))
(define-constant ERR_PROJECT_EXISTS (err u3002))
(define-constant ERR_INVALID_DATA (err u3003))
(define-constant ERR_VERIFICATION_FAILED (err u3004))
(define-constant ERR_INSUFFICIENT_DATA (err u3005))
(define-constant MIN_FOREST_COVERAGE u10) ;; 10% minimum coverage
(define-constant MAX_FOREST_COVERAGE u100) ;; 100% maximum coverage
(define-constant MIN_ENERGY_OUTPUT u1) ;; 1 kWh minimum
(define-constant VERIFICATION_THRESHOLD u75) ;; 75% confidence threshold
(define-constant DATA_VALIDITY_PERIOD u8760) ;; ~6 months in blocks

;; Data Variables
(define-data-var total-projects-verified uint u0)
(define-data-var total-data-points uint u0)
(define-data-var verification-enabled bool true)
(define-data-var next-project-id uint u1)

;; Data Maps
(define-map carbon-projects
    { project-id: uint }
    {
        owner: principal,
        project-type: (string-ascii 32),
        location-lat: int,
        location-lng: int,
        baseline-data: uint,
        verification-status: (string-ascii 16),
        last-verified: uint,
        carbon-credits-earned: uint,
        is-active: bool
    }
)

(define-map satellite-data
    { project-id: uint, timestamp: uint }
    {
        forest-coverage: uint,
        energy-output: uint,
        carbon-sequestration: uint,
        data-source: (string-ascii 64),
        confidence-score: uint,
        verification-hash: (string-ascii 64)
    }
)

(define-map project-verification-history
    { project-id: uint, verification-round: uint }
    {
        verifier: principal,
        verification-timestamp: uint,
        data-points-used: uint,
        verification-result: bool,
        credits-issued: uint,
        notes: (string-ascii 256)
    }
)

(define-map authorized-verifiers principal bool)
(define-map data-source-registry
    { source-id: (string-ascii 64) }
    {
        source-type: (string-ascii 32),
        reliability-score: uint,
        last-updated: uint,
        is-active: bool
    }
)

;; Private Functions
(define-private (is-authorized (user principal))
    (or (is-eq user CONTRACT_OWNER)
        (default-to false (map-get? authorized-verifiers user)))
)

(define-private (validate-forest-coverage (coverage uint))
    (and (>= coverage MIN_FOREST_COVERAGE) (<= coverage MAX_FOREST_COVERAGE))
)

(define-private (calculate-carbon-credits (project-type (string-ascii 32)) (data uint))
    (if (is-eq project-type "forest")
        (/ (* data u2) u100) ;; 2 credits per 100 units for forest
        (if (is-eq project-type "energy")
            (/ data u1000) ;; 1 credit per 1000 kWh
            (/ data u500) ;; default calculation
        )
    )
)

(define-private (is-data-fresh (timestamp uint))
    (<= (- block-height timestamp) DATA_VALIDITY_PERIOD)
)

;; Public Functions

;; Register a new carbon offset project
(define-public (register-project
    (project-type (string-ascii 32))
    (location-lat int)
    (location-lng int)
    (baseline-data uint)
)
    (begin
        (asserts! (var-get verification-enabled) ERR_UNAUTHORIZED)
        (asserts! (> baseline-data u0) ERR_INVALID_DATA)
        
        (let (
            (project-id (var-get next-project-id))
        )
        (map-set carbon-projects
            { project-id: project-id }
            {
                owner: tx-sender,
                project-type: project-type,
                location-lat: location-lat,
                location-lng: location-lng,
                baseline-data: baseline-data,
                verification-status: "pending",
                last-verified: u0,
                carbon-credits-earned: u0,
                is-active: true
            }
        )
        (var-set next-project-id (+ project-id u1))
        (ok project-id))
    )
)

;; Submit satellite data for verification
(define-public (submit-satellite-data
    (project-id uint)
    (forest-coverage uint)
    (energy-output uint)
    (carbon-sequestration uint)
    (data-source (string-ascii 64))
    (confidence-score uint)
    (verification-hash (string-ascii 64))
)
    (begin
        (asserts! (is-authorized tx-sender) ERR_UNAUTHORIZED)
        (asserts! (is-some (map-get? carbon-projects { project-id: project-id })) ERR_PROJECT_NOT_FOUND)
        (asserts! (>= confidence-score VERIFICATION_THRESHOLD) ERR_VERIFICATION_FAILED)
        
        (map-set satellite-data
            { project-id: project-id, timestamp: block-height }
            {
                forest-coverage: forest-coverage,
                energy-output: energy-output,
                carbon-sequestration: carbon-sequestration,
                data-source: data-source,
                confidence-score: confidence-score,
                verification-hash: verification-hash
            }
        )
        (var-set total-data-points (+ (var-get total-data-points) u1))
        (ok true)
    )
)

;; Verify project and calculate credits
(define-public (verify-project (project-id uint) (verification-round uint))
    (begin
        (asserts! (is-authorized tx-sender) ERR_UNAUTHORIZED)
        
        (let (
            (project-data (unwrap! (map-get? carbon-projects { project-id: project-id }) ERR_PROJECT_NOT_FOUND))
            (latest-data (unwrap! (map-get? satellite-data { project-id: project-id, timestamp: block-height }) ERR_INSUFFICIENT_DATA))
            (credits-earned (calculate-carbon-credits 
                (get project-type project-data)
                (get carbon-sequestration latest-data)
            ))
        )
        
        (map-set project-verification-history
            { project-id: project-id, verification-round: verification-round }
            {
                verifier: tx-sender,
                verification-timestamp: block-height,
                data-points-used: u1,
                verification-result: true,
                credits-issued: credits-earned,
                notes: "Automated satellite verification"
            }
        )
        
        (map-set carbon-projects
            { project-id: project-id }
            (merge project-data {
                verification-status: "verified",
                last-verified: block-height,
                carbon-credits-earned: (+ (get carbon-credits-earned project-data) credits-earned)
            })
        )
        
        (var-set total-projects-verified (+ (var-get total-projects-verified) u1))
        (ok credits-earned))
    )
)

;; Register data source
(define-public (register-data-source
    (source-id (string-ascii 64))
    (source-type (string-ascii 32))
    (reliability-score uint)
)
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (asserts! (<= reliability-score u100) ERR_INVALID_DATA)
        
        (map-set data-source-registry
            { source-id: source-id }
            {
                source-type: source-type,
                reliability-score: reliability-score,
                last-updated: block-height,
                is-active: true
            }
        )
        (ok true)
    )
)

;; Administrative Functions
(define-public (add-verifier (verifier principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (map-set authorized-verifiers verifier true)
        (ok true)
    )
)

(define-public (toggle-verification (enabled bool))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (var-set verification-enabled enabled)
        (ok enabled)
    )
)

;; Read-only Functions
(define-read-only (get-project-data (project-id uint))
    (map-get? carbon-projects { project-id: project-id })
)

(define-read-only (get-satellite-data (project-id uint) (timestamp uint))
    (map-get? satellite-data { project-id: project-id, timestamp: timestamp })
)

(define-read-only (get-verification-history (project-id uint) (verification-round uint))
    (map-get? project-verification-history { project-id: project-id, verification-round: verification-round })
)

(define-read-only (get-verification-stats)
    {
        total-projects: (var-get total-projects-verified),
        total-data-points: (var-get total-data-points),
        verification-enabled: (var-get verification-enabled),
        next-project-id: (var-get next-project-id)
    }
)

(define-read-only (get-data-source-info (source-id (string-ascii 64)))
    (map-get? data-source-registry { source-id: source-id })
)

(define-read-only (is-verifier-authorized (verifier principal))
    (default-to false (map-get? authorized-verifiers verifier))
)
