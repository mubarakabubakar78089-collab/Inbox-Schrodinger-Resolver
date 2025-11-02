;; title: graceful-deferment-synthesizer
;; version: 1.0.0
;; summary: Generates humane delays that feel like progress
;; description: Creates meaningful deferments that maintain relationships while managing 
;;              workload through intelligent delay generation and progress-oriented messaging

;; Constants
(define-constant ERR-UNAUTHORIZED (err u200))
(define-constant ERR-NOT-FOUND (err u201))
(define-constant ERR-INVALID-DELAY (err u202))
(define-constant ERR-INVALID-URGENCY (err u203))
(define-constant ERR-ALREADY-EXISTS (err u204))

(define-constant DELAY-MINIMAL u1)
(define-constant DELAY-SHORT u2)
(define-constant DELAY-MEDIUM u3)
(define-constant DELAY-LONG u4)
(define-constant DELAY-EXTENDED u5)

(define-constant URGENCY-LOW u1)
(define-constant URGENCY-NORMAL u2)
(define-constant URGENCY-HIGH u3)
(define-constant URGENCY-CRITICAL u4)

(define-constant BLOCKS-PER-DAY u144)
(define-constant RELATIONSHIP-THRESHOLD u70)

;; Data Variables
(define-data-var total-deferments uint u0)
(define-data-var total-completed-deferments uint u0)
(define-data-var contract-administrator principal tx-sender)

;; Data Maps
(define-map deferments
  { deferment-id: uint }
  {
    requester: principal,
    responder: principal,
    urgency-level: uint,
    delay-type: uint,
    initial-block: uint,
    target-completion-block: uint,
    actual-completion-block: (optional uint),
    relationship-score: uint,
    is-completed: bool
  }
)

(define-map deferment-messages
  { deferment-id: uint }
  {
    progress-indicator: (string-ascii 100),
    estimated-timeline: (string-ascii 50),
    next-update-block: uint
  }
)

(define-map relationship-tracking
  { requester: principal, responder: principal }
  {
    total-interactions: uint,
    successful-completions: uint,
    average-delay: uint,
    trust-score: uint
  }
)

(define-map delay-templates
  { delay-type: uint }
  {
    block-duration: uint,
    progress-message: (string-ascii 100),
    timeline-description: (string-ascii 50)
  }
)

;; Initialize delay templates
(map-set delay-templates { delay-type: DELAY-MINIMAL }
  { block-duration: (* BLOCKS-PER-DAY u1),
    progress-message: "Quick turnaround - processing within 24 hours",
    timeline-description: "1 day" })

(map-set delay-templates { delay-type: DELAY-SHORT }
  { block-duration: (* BLOCKS-PER-DAY u3),
    progress-message: "In review - expect response within 3 business days",
    timeline-description: "3 days" })

(map-set delay-templates { delay-type: DELAY-MEDIUM }
  { block-duration: (* BLOCKS-PER-DAY u7),
    progress-message: "Thoughtful review in progress - within one week",
    timeline-description: "1 week" })

(map-set delay-templates { delay-type: DELAY-LONG }
  { block-duration: (* BLOCKS-PER-DAY u14),
    progress-message: "Comprehensive evaluation underway - approximately two weeks",
    timeline-description: "2 weeks" })

(map-set delay-templates { delay-type: DELAY-EXTENDED }
  { block-duration: (* BLOCKS-PER-DAY u30),
    progress-message: "Detailed consideration required - target one month timeline",
    timeline-description: "1 month" })

;; Private Functions
(define-private (calculate-delay-type (urgency uint) (relationship-score uint))
  (if (is-eq urgency URGENCY-CRITICAL)
    DELAY-MINIMAL
    (if (is-eq urgency URGENCY-HIGH)
      (if (>= relationship-score RELATIONSHIP-THRESHOLD) DELAY-SHORT DELAY-MEDIUM)
      (if (is-eq urgency URGENCY-NORMAL)
        DELAY-MEDIUM
        (if (>= relationship-score RELATIONSHIP-THRESHOLD) DELAY-LONG DELAY-EXTENDED)
      )
    )
  )
)

(define-private (calculate-relationship-score (total-interactions uint) (successful-completions uint))
  (if (is-eq total-interactions u0)
    u50
    (/ (* successful-completions u100) total-interactions)
  )
)

(define-private (validate-urgency (urgency uint))
  (and (>= urgency URGENCY-LOW) (<= urgency URGENCY-CRITICAL))
)

(define-private (validate-delay-type (delay-type uint))
  (and (>= delay-type DELAY-MINIMAL) (<= delay-type DELAY-EXTENDED))
)

(define-private (update-relationship (requester principal) (responder principal) (completed bool))
  (let
    (
      (current-rel (default-to 
        { total-interactions: u0, successful-completions: u0, average-delay: u0, trust-score: u50 }
        (map-get? relationship-tracking { requester: requester, responder: responder })
      ))
      (new-interactions (+ (get total-interactions current-rel) u1))
      (new-completions (if completed 
                         (+ (get successful-completions current-rel) u1) 
                         (get successful-completions current-rel)))
    )
    (map-set relationship-tracking
      { requester: requester, responder: responder }
      (merge current-rel {
        total-interactions: new-interactions,
        successful-completions: new-completions,
        trust-score: (calculate-relationship-score new-interactions new-completions)
      })
    )
  )
)

;; Public Functions
(define-public (create-deferment (responder principal) (urgency-level uint))
  (let
    (
      (deferment-id (+ (var-get total-deferments) u1))
      (relationship (map-get? relationship-tracking 
        { requester: tx-sender, responder: responder }))
      (relationship-score (if (is-some relationship)
                            (get trust-score (unwrap-panic relationship))
                            u50))
      (delay-type (calculate-delay-type urgency-level relationship-score))
      (delay-template (unwrap-panic (map-get? delay-templates { delay-type: delay-type })))
      (target-block (+ stacks-block-height (get block-duration delay-template)))
    )
    (asserts! (validate-urgency urgency-level) ERR-INVALID-URGENCY)
    
    (map-set deferments
      { deferment-id: deferment-id }
      {
        requester: tx-sender,
        responder: responder,
        urgency-level: urgency-level,
        delay-type: delay-type,
        initial-block: stacks-block-height,
        target-completion-block: target-block,
        actual-completion-block: none,
        relationship-score: relationship-score,
        is-completed: false
      }
    )
    
    (map-set deferment-messages
      { deferment-id: deferment-id }
      {
        progress-indicator: (get progress-message delay-template),
        estimated-timeline: (get timeline-description delay-template),
        next-update-block: (+ stacks-block-height (/ (get block-duration delay-template) u2))
      }
    )
    
    (var-set total-deferments deferment-id)
    (update-relationship tx-sender responder false)
    (ok deferment-id)
  )
)

(define-public (complete-deferment (deferment-id uint))
  (let
    (
      (deferment (unwrap! (map-get? deferments { deferment-id: deferment-id }) ERR-NOT-FOUND))
    )
    (asserts! (is-eq (get responder deferment) tx-sender) ERR-UNAUTHORIZED)
    (asserts! (not (get is-completed deferment)) ERR-ALREADY-EXISTS)
    
    (map-set deferments
      { deferment-id: deferment-id }
      (merge deferment {
        actual-completion-block: (some stacks-block-height),
        is-completed: true
      })
    )
    
    (var-set total-completed-deferments (+ (var-get total-completed-deferments) u1))
    (update-relationship (get requester deferment) (get responder deferment) true)
    (ok true)
  )
)

(define-public (update-progress-message (deferment-id uint) (new-message (string-ascii 100)))
  (let
    (
      (deferment (unwrap! (map-get? deferments { deferment-id: deferment-id }) ERR-NOT-FOUND))
      (current-msg (unwrap! (map-get? deferment-messages { deferment-id: deferment-id }) ERR-NOT-FOUND))
    )
    (asserts! (is-eq (get responder deferment) tx-sender) ERR-UNAUTHORIZED)
    (asserts! (not (get is-completed deferment)) ERR-ALREADY-EXISTS)
    
    (map-set deferment-messages
      { deferment-id: deferment-id }
      (merge current-msg { progress-indicator: new-message })
    )
    (ok true)
  )
)

(define-public (extend-deferment (deferment-id uint) (additional-blocks uint))
  (let
    (
      (deferment (unwrap! (map-get? deferments { deferment-id: deferment-id }) ERR-NOT-FOUND))
    )
    (asserts! (is-eq (get responder deferment) tx-sender) ERR-UNAUTHORIZED)
    (asserts! (not (get is-completed deferment)) ERR-ALREADY-EXISTS)
    (asserts! (<= additional-blocks (* BLOCKS-PER-DAY u30)) ERR-INVALID-DELAY)
    
    (map-set deferments
      { deferment-id: deferment-id }
      (merge deferment {
        target-completion-block: (+ (get target-completion-block deferment) additional-blocks)
      })
    )
    (ok true)
  )
)

;; Read-Only Functions
(define-read-only (get-deferment (deferment-id uint))
  (map-get? deferments { deferment-id: deferment-id })
)

(define-read-only (get-deferment-message (deferment-id uint))
  (map-get? deferment-messages { deferment-id: deferment-id })
)

(define-read-only (get-relationship-status (requester principal) (responder principal))
  (map-get? relationship-tracking { requester: requester, responder: responder })
)

(define-read-only (get-delay-template (delay-type uint))
  (map-get? delay-templates { delay-type: delay-type })
)

(define-read-only (calculate-recommended-delay (urgency uint) (requester principal) (responder principal))
  (let
    (
      (relationship (map-get? relationship-tracking 
        { requester: requester, responder: responder }))
      (relationship-score (if (is-some relationship)
                            (get trust-score (unwrap-panic relationship))
                            u50))
    )
    (ok {
      recommended-delay-type: (calculate-delay-type urgency relationship-score),
      relationship-score: relationship-score
    })
  )
)

(define-read-only (is-deferment-overdue (deferment-id uint))
  (match (map-get? deferments { deferment-id: deferment-id })
    deferment 
      (ok (and 
        (not (get is-completed deferment))
        (> stacks-block-height (get target-completion-block deferment))
      ))
    ERR-NOT-FOUND
  )
)

(define-read-only (get-global-statistics)
  (ok {
    total-deferments: (var-get total-deferments),
    completed-deferments: (var-get total-completed-deferments),
    pending-deferments: (- (var-get total-deferments) (var-get total-completed-deferments)),
    completion-rate: (if (> (var-get total-deferments) u0)
                       (/ (* (var-get total-completed-deferments) u100) (var-get total-deferments))
                       u0)
  })
)

(define-read-only (get-administrator)
  (ok (var-get contract-administrator))
)

