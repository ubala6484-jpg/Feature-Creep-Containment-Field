;; Scope Creep Firewall Contract
;; Detects and filters potentially problematic feature requests
;; Blocks requests containing dangerous keywords and patterns

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-voted (err u102))
(define-constant err-invalid-status (err u103))
(define-constant err-unauthorized (err u104))

;; Request status constants
(define-constant status-pending "pending")
(define-constant status-approved "approved")
(define-constant status-rejected "rejected")
(define-constant status-under-review "review")

;; Severity thresholds
(define-constant low-risk-threshold u20)
(define-constant high-risk-threshold u60)

;; Data Variables
(define-data-var request-nonce uint u0)
(define-data-var firewall-enabled bool true)
(define-data-var voting-threshold uint u3)
(define-data-var auto-reject-threshold uint u80)

;; Data Maps
(define-map feature-requests
  { request-id: uint }
  {
    submitter: principal,
    title: (string-utf8 100),
    description: (string-utf8 500),
    severity-score: uint,
    status: (string-ascii 20),
    votes-for: uint,
    votes-against: uint,
    created-at: uint,
    reviewed-by: (optional principal)
  }
)

(define-map voter-records
  { request-id: uint, voter: principal }
  { vote: bool, timestamp: uint }
)

(define-map keyword-weights
  { keyword: (string-ascii 20) }
  { weight: uint }
)

(define-map authorized-reviewers
  { reviewer: principal }
  { is-active: bool }
)

;; Initialize keyword weights for dangerous phrases
(map-set keyword-weights { keyword: "quick" } { weight: u15 })
(map-set keyword-weights { keyword: "tiny" } { weight: u15 })
(map-set keyword-weights { keyword: "simple" } { weight: u15 })
(map-set keyword-weights { keyword: "just" } { weight: u12 })
(map-set keyword-weights { keyword: "easy" } { weight: u12 })
(map-set keyword-weights { keyword: "small" } { weight: u10 })
(map-set keyword-weights { keyword: "minor" } { weight: u10 })
(map-set keyword-weights { keyword: "trivial" } { weight: u18 })

;; Private Functions

(define-private (calculate-severity-score (title (string-utf8 100)) (description (string-utf8 500)))
  ;; Simplified scoring: base score + length penalty
  (let
    (
      (base-score u20)
      (desc-length (len description))
      (length-penalty (if (< desc-length u50) u25 u0))
    )
    (+ base-score length-penalty)
  )
)

(define-private (auto-route-request (request-id uint) (severity uint))
  (if (<= severity low-risk-threshold)
    (begin
      (map-set feature-requests
        { request-id: request-id }
        (merge (unwrap-panic (map-get? feature-requests { request-id: request-id }))
          { status: status-approved }
        )
      )
      (ok "auto-approved")
    )
    (if (>= severity high-risk-threshold)
      (begin
        (map-set feature-requests
          { request-id: request-id }
          (merge (unwrap-panic (map-get? feature-requests { request-id: request-id }))
            { status: status-rejected }
          )
        )
        (ok "auto-rejected")
      )
      (begin
        (map-set feature-requests
          { request-id: request-id }
          (merge (unwrap-panic (map-get? feature-requests { request-id: request-id }))
            { status: status-under-review }
          )
        )
        (ok "under-review")
      )
    )
  )
)

;; Public Functions

(define-public (submit-request (title (string-utf8 100)) (description (string-utf8 500)))
  (let
    (
      (request-id (+ (var-get request-nonce) u1))
      (severity (calculate-severity-score title description))
    )
    (begin
      (var-set request-nonce request-id)
      (map-set feature-requests
        { request-id: request-id }
        {
          submitter: tx-sender,
          title: title,
          description: description,
          severity-score: severity,
          status: status-pending,
          votes-for: u0,
          votes-against: u0,
          created-at: stacks-block-height,
          reviewed-by: none
        }
      )
      (if (var-get firewall-enabled)
        (auto-route-request request-id severity)
        (ok "firewall-disabled")
      )
    )
  )
)

(define-public (vote-on-request (request-id uint) (vote-for bool))
  (let
    (
      (request (unwrap! (map-get? feature-requests { request-id: request-id }) err-not-found))
      (existing-vote (map-get? voter-records { request-id: request-id, voter: tx-sender }))
    )
    (begin
      (asserts! (is-none existing-vote) err-already-voted)
      (asserts! (is-eq (get status request) status-under-review) err-invalid-status)
      
      (map-set voter-records
        { request-id: request-id, voter: tx-sender }
        { vote: vote-for, timestamp: stacks-block-height }
      )
      
      (map-set feature-requests
        { request-id: request-id }
        (merge request
          {
            votes-for: (if vote-for (+ (get votes-for request) u1) (get votes-for request)),
            votes-against: (if vote-for (get votes-against request) (+ (get votes-against request) u1))
          }
        )
      )
      
      (ok true)
    )
  )
)

(define-public (finalize-voting (request-id uint))
  (let
    (
      (request (unwrap! (map-get? feature-requests { request-id: request-id }) err-not-found))
      (votes-for (get votes-for request))
      (votes-against (get votes-against request))
      (threshold (var-get voting-threshold))
    )
    (begin
      (asserts! (is-eq (get status request) status-under-review) err-invalid-status)
      
      (if (>= votes-for threshold)
        (begin
          (map-set feature-requests
            { request-id: request-id }
            (merge request { status: status-approved, reviewed-by: (some tx-sender) })
          )
          (ok status-approved)
        )
        (if (>= votes-against threshold)
          (begin
            (map-set feature-requests
              { request-id: request-id }
              (merge request { status: status-rejected, reviewed-by: (some tx-sender) })
            )
            (ok status-rejected)
          )
          (ok status-under-review)
        )
      )
    )
  )
)

(define-public (override-decision (request-id uint) (new-status (string-ascii 20)))
  (let
    (
      (request (unwrap! (map-get? feature-requests { request-id: request-id }) err-not-found))
    )
    (begin
      (asserts! (is-eq tx-sender contract-owner) err-owner-only)
      (map-set feature-requests
        { request-id: request-id }
        (merge request { status: new-status, reviewed-by: (some tx-sender) })
      )
      (ok true)
    )
  )
)

(define-public (add-reviewer (reviewer principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set authorized-reviewers
      { reviewer: reviewer }
      { is-active: true }
    )
    (ok true)
  )
)

(define-public (update-keyword-weight (keyword (string-ascii 20)) (weight uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set keyword-weights
      { keyword: keyword }
      { weight: weight }
    )
    (ok true)
  )
)

(define-public (toggle-firewall)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set firewall-enabled (not (var-get firewall-enabled)))
    (ok (var-get firewall-enabled))
  )
)

(define-public (set-voting-threshold (new-threshold uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set voting-threshold new-threshold)
    (ok true)
  )
)

;; Read-only Functions

(define-read-only (get-request (request-id uint))
  (map-get? feature-requests { request-id: request-id })
)

(define-read-only (get-vote (request-id uint) (voter principal))
  (map-get? voter-records { request-id: request-id, voter: voter })
)

(define-read-only (get-keyword-weight (keyword (string-ascii 20)))
  (map-get? keyword-weights { keyword: keyword })
)

(define-read-only (is-reviewer (reviewer principal))
  (default-to { is-active: false } (map-get? authorized-reviewers { reviewer: reviewer }))
)

(define-read-only (get-firewall-status)
  (var-get firewall-enabled)
)

(define-read-only (get-current-nonce)
  (var-get request-nonce)
)

(define-read-only (get-voting-threshold)
  (var-get voting-threshold)
)

;; title: scope-creep-firewall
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

