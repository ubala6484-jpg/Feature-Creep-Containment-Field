;; Acceptance Criteria Compiler Contract
;; Transforms vague requirements into concrete, testable acceptance criteria
;; Ensures features have clear definitions of 'done' before implementation

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-already-approved (err u202))
(define-constant err-incomplete-criteria (err u203))
(define-constant err-unauthorized (err u204))
(define-constant err-invalid-requirement (err u205))

;; Criteria status constants
(define-constant criteria-draft "draft")
(define-constant criteria-review "review")
(define-constant criteria-approved "approved")
(define-constant criteria-rejected "rejected")

;; Minimum requirements
(define-constant min-test-cases u3)
(define-constant min-approvals u2)

;; Data Variables
(define-data-var criteria-nonce uint u0)
(define-data-var requirement-nonce uint u0)
(define-data-var compiler-enabled bool true)
(define-data-var min-approval-count uint u2)

;; Data Maps
(define-map requirements
  { requirement-id: uint }
  {
    submitter: principal,
    title: (string-utf8 100),
    description: (string-utf8 500),
    business-value: (string-utf8 300),
    status: (string-ascii 20),
    created-at: uint,
    approved-at: (optional uint)
  }
)

(define-map acceptance-criteria
  { criteria-id: uint }
  {
    requirement-id: uint,
    description: (string-utf8 300),
    given-context: (string-utf8 200),
    when-action: (string-utf8 200),
    then-outcome: (string-utf8 200),
    test-case-count: uint,
    status: (string-ascii 20),
    created-at: uint
  }
)

(define-map test-cases
  { criteria-id: uint, test-index: uint }
  {
    scenario: (string-utf8 200),
    expected-result: (string-utf8 200),
    priority: uint
  }
)

(define-map stakeholder-approvals
  { criteria-id: uint, approver: principal }
  {
    approved: bool,
    timestamp: uint,
    comments: (string-utf8 200)
  }
)

(define-map authorized-stakeholders
  { stakeholder: principal }
  { is-active: bool, role: (string-ascii 30) }
)

(define-map requirement-criteria-link
  { requirement-id: uint }
  { criteria-ids: (list 10 uint), total-count: uint }
)

;; Private Functions

(define-private (validate-requirement (description (string-utf8 500)))
  ;; Check if requirement has sufficient detail
  (let
    (
      (desc-length (len description))
    )
    (> desc-length u30)
  )
)

(define-private (calculate-completeness-score (test-count uint))
  (if (>= test-count min-test-cases)
    u100
    (* (/ (* test-count u100) min-test-cases) u1)
  )
)

(define-private (add-criteria-to-requirement (requirement-id uint) (criteria-id uint))
  (let
    (
      (existing-link (default-to 
        { criteria-ids: (list), total-count: u0 }
        (map-get? requirement-criteria-link { requirement-id: requirement-id })
      ))
      (current-ids (get criteria-ids existing-link))
      (new-ids (unwrap-panic (as-max-len? (append current-ids criteria-id) u10)))
    )
    (map-set requirement-criteria-link
      { requirement-id: requirement-id }
      {
        criteria-ids: new-ids,
        total-count: (+ (get total-count existing-link) u1)
      }
    )
  )
)

;; Public Functions

(define-public (submit-requirement 
    (title (string-utf8 100))
    (description (string-utf8 500))
    (business-value (string-utf8 300))
  )
  (let
    (
      (requirement-id (+ (var-get requirement-nonce) u1))
    )
    (begin
      (asserts! (validate-requirement description) err-invalid-requirement)
      (var-set requirement-nonce requirement-id)
      (map-set requirements
        { requirement-id: requirement-id }
        {
          submitter: tx-sender,
          title: title,
          description: description,
          business-value: business-value,
          status: criteria-draft,
          created-at: stacks-block-height,
          approved-at: none
        }
      )
      (ok requirement-id)
    )
  )
)

(define-public (compile-criteria
    (requirement-id uint)
    (description (string-utf8 300))
    (given (string-utf8 200))
    (when (string-utf8 200))
    (then (string-utf8 200))
  )
  (let
    (
      (criteria-id (+ (var-get criteria-nonce) u1))
      (requirement (unwrap! (map-get? requirements { requirement-id: requirement-id }) err-not-found))
    )
    (begin
      (var-set criteria-nonce criteria-id)
      (map-set acceptance-criteria
        { criteria-id: criteria-id }
        {
          requirement-id: requirement-id,
          description: description,
          given-context: given,
          when-action: when,
          then-outcome: then,
          test-case-count: u0,
          status: criteria-draft,
          created-at: stacks-block-height
        }
      )
      (add-criteria-to-requirement requirement-id criteria-id)
      (ok criteria-id)
    )
  )
)

(define-public (add-test-case
    (criteria-id uint)
    (test-index uint)
    (scenario (string-utf8 200))
    (expected-result (string-utf8 200))
    (priority uint)
  )
  (let
    (
      (criteria (unwrap! (map-get? acceptance-criteria { criteria-id: criteria-id }) err-not-found))
    )
    (begin
      (map-set test-cases
        { criteria-id: criteria-id, test-index: test-index }
        {
          scenario: scenario,
          expected-result: expected-result,
          priority: priority
        }
      )
      (map-set acceptance-criteria
        { criteria-id: criteria-id }
        (merge criteria { test-case-count: (+ (get test-case-count criteria) u1) })
      )
      (ok true)
    )
  )
)

(define-public (submit-for-review (criteria-id uint))
  (let
    (
      (criteria (unwrap! (map-get? acceptance-criteria { criteria-id: criteria-id }) err-not-found))
    )
    (begin
      (asserts! (>= (get test-case-count criteria) min-test-cases) err-incomplete-criteria)
      (map-set acceptance-criteria
        { criteria-id: criteria-id }
        (merge criteria { status: criteria-review })
      )
      (ok true)
    )
  )
)

(define-public (approve-criteria
    (criteria-id uint)
    (comments (string-utf8 200))
  )
  (let
    (
      (criteria (unwrap! (map-get? acceptance-criteria { criteria-id: criteria-id }) err-not-found))
      (existing-approval (map-get? stakeholder-approvals { criteria-id: criteria-id, approver: tx-sender }))
      (stakeholder (unwrap! (map-get? authorized-stakeholders { stakeholder: tx-sender }) err-unauthorized))
    )
    (begin
      (asserts! (is-none existing-approval) err-already-approved)
      (asserts! (get is-active stakeholder) err-unauthorized)
      (asserts! (is-eq (get status criteria) criteria-review) err-invalid-requirement)
      
      (map-set stakeholder-approvals
        { criteria-id: criteria-id, approver: tx-sender }
        {
          approved: true,
          timestamp: stacks-block-height,
          comments: comments
        }
      )
      (ok true)
    )
  )
)

(define-public (finalize-criteria (criteria-id uint))
  (let
    (
      (criteria (unwrap! (map-get? acceptance-criteria { criteria-id: criteria-id }) err-not-found))
      (approval-count (get-approval-count criteria-id))
    )
    (begin
      (asserts! (is-eq (get status criteria) criteria-review) err-invalid-requirement)
      (asserts! (>= approval-count (var-get min-approval-count)) err-incomplete-criteria)
      
      (map-set acceptance-criteria
        { criteria-id: criteria-id }
        (merge criteria { status: criteria-approved })
      )
      
      ;; Update requirement status
      (let
        (
          (requirement-id (get requirement-id criteria))
          (requirement (unwrap! (map-get? requirements { requirement-id: requirement-id }) err-not-found))
        )
        (map-set requirements
          { requirement-id: requirement-id }
          (merge requirement { status: criteria-approved, approved-at: (some stacks-block-height) })
        )
      )
      (ok true)
    )
  )
)

(define-public (add-stakeholder (stakeholder principal) (role (string-ascii 30)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set authorized-stakeholders
      { stakeholder: stakeholder }
      { is-active: true, role: role }
    )
    (ok true)
  )
)

(define-public (update-min-approvals (new-min uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set min-approval-count new-min)
    (ok true)
  )
)

(define-public (toggle-compiler)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set compiler-enabled (not (var-get compiler-enabled)))
    (ok (var-get compiler-enabled))
  )
)

;; Read-only Functions

(define-read-only (get-requirement (requirement-id uint))
  (map-get? requirements { requirement-id: requirement-id })
)

(define-read-only (get-criteria (criteria-id uint))
  (map-get? acceptance-criteria { criteria-id: criteria-id })
)

(define-read-only (get-test-case (criteria-id uint) (test-index uint))
  (map-get? test-cases { criteria-id: criteria-id, test-index: test-index })
)

(define-read-only (get-approval (criteria-id uint) (approver principal))
  (map-get? stakeholder-approvals { criteria-id: criteria-id, approver: approver })
)

(define-read-only (is-stakeholder (stakeholder principal))
  (default-to { is-active: false, role: "" } (map-get? authorized-stakeholders { stakeholder: stakeholder }))
)

(define-read-only (get-requirement-criteria (requirement-id uint))
  (map-get? requirement-criteria-link { requirement-id: requirement-id })
)

(define-read-only (get-compiler-status)
  (var-get compiler-enabled)
)

(define-read-only (get-current-criteria-nonce)
  (var-get criteria-nonce)
)

(define-read-only (get-current-requirement-nonce)
  (var-get requirement-nonce)
)

(define-read-only (get-min-approval-count)
  (var-get min-approval-count)
)

;; Helper function to count approvals (simplified)
(define-read-only (get-approval-count (criteria-id uint))
  ;; In a real implementation, this would iterate through all approvals
  ;; For now, returns a placeholder
  u0
)

;; title: acceptance-criteria-compiler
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

