;; title: expectation-collapse-engine
;; version: 1.0.0
;; summary: Determines which messages require reality and which require archives
;; description: Acts as the quantum observer, collapsing email states from superposition 
;;              into definitive classifications based on priority, urgency, and context

;; Constants
(define-constant ERR-UNAUTHORIZED (err u100))
(define-constant ERR-NOT-FOUND (err u101))
(define-constant ERR-INVALID-STATE (err u102))
(define-constant ERR-INVALID-PRIORITY (err u103))
(define-constant ERR-ALREADY-PROCESSED (err u104))

(define-constant STATE-SUPERPOSITION u0)
(define-constant STATE-HANDLED u1)
(define-constant STATE-ARCHIVED u2)

(define-constant PRIORITY-LOW u1)
(define-constant PRIORITY-MEDIUM u2)
(define-constant PRIORITY-HIGH u3)
(define-constant PRIORITY-CRITICAL u4)

(define-constant THRESHOLD-ARCHIVE u50)
(define-constant THRESHOLD-IMMEDIATE u80)

;; Data Variables
(define-data-var total-messages uint u0)
(define-data-var total-handled uint u0)
(define-data-var total-archived uint u0)
(define-data-var contract-owner principal tx-sender)

;; Data Maps
(define-map messages
  { message-id: uint }
  {
    sender: principal,
    priority: uint,
    urgency-score: uint,
    context-score: uint,
    state: uint,
    collapse-timestamp: uint,
    observer: (optional principal)
  }
)

(define-map message-metadata
  { message-id: uint }
  {
    subject-hash: (buff 32),
    category: (string-ascii 50),
    requires-response: bool,
    deadline: (optional uint)
  }
)

(define-map user-statistics
  { user: principal }
  {
    messages-sent: uint,
    messages-observed: uint,
    accuracy-rating: uint
  }
)

;; Private Functions
(define-private (calculate-collapse-score (priority uint) (urgency uint) (context uint))
  (let
    (
      (priority-weight (* priority u25))
      (urgency-weight (* urgency u40))
      (context-weight (* context u35))
    )
    (/ (+ priority-weight urgency-weight context-weight) u100)
  )
)

(define-private (update-user-stats (user principal) (is-observer bool))
  (let
    (
      (current-stats (default-to 
        { messages-sent: u0, messages-observed: u0, accuracy-rating: u50 }
        (map-get? user-statistics { user: user })
      ))
    )
    (map-set user-statistics
      { user: user }
      (if is-observer
        (merge current-stats { messages-observed: (+ (get messages-observed current-stats) u1) })
        (merge current-stats { messages-sent: (+ (get messages-sent current-stats) u1) })
      )
    )
  )
)

(define-private (validate-priority (priority uint))
  (and (>= priority PRIORITY-LOW) (<= priority PRIORITY-CRITICAL))
)

(define-private (validate-score (score uint))
  (<= score u100)
)

;; Public Functions
(define-public (register-message (priority uint) (urgency-score uint) (context-score uint) 
                                 (subject-hash (buff 32)) (category (string-ascii 50)) 
                                 (requires-response bool) (deadline (optional uint)))
  (let
    (
      (message-id (+ (var-get total-messages) u1))
    )
    (asserts! (validate-priority priority) ERR-INVALID-PRIORITY)
    (asserts! (validate-score urgency-score) ERR-INVALID-STATE)
    (asserts! (validate-score context-score) ERR-INVALID-STATE)
    
    (map-set messages
      { message-id: message-id }
      {
        sender: tx-sender,
        priority: priority,
        urgency-score: urgency-score,
        context-score: context-score,
        state: STATE-SUPERPOSITION,
        collapse-timestamp: u0,
        observer: none
      }
    )
    
    (map-set message-metadata
      { message-id: message-id }
      {
        subject-hash: subject-hash,
        category: category,
        requires-response: requires-response,
        deadline: deadline
      }
    )
    
    (var-set total-messages message-id)
    (update-user-stats tx-sender false)
    (ok message-id)
  )
)

(define-public (collapse-observation (message-id uint))
  (let
    (
      (message (unwrap! (map-get? messages { message-id: message-id }) ERR-NOT-FOUND))
      (collapse-score (calculate-collapse-score 
        (get priority message) 
        (get urgency-score message) 
        (get context-score message)
      ))
      (new-state (if (>= collapse-score THRESHOLD-IMMEDIATE)
                    STATE-HANDLED
                    (if (<= collapse-score THRESHOLD-ARCHIVE)
                        STATE-ARCHIVED
                        STATE-HANDLED)))
    )
    (asserts! (is-eq (get state message) STATE-SUPERPOSITION) ERR-ALREADY-PROCESSED)
    
    (map-set messages
      { message-id: message-id }
      (merge message {
        state: new-state,
        collapse-timestamp: stacks-block-height,
        observer: (some tx-sender)
      })
    )
    
    (if (is-eq new-state STATE-HANDLED)
      (var-set total-handled (+ (var-get total-handled) u1))
      (var-set total-archived (+ (var-get total-archived) u1))
    )
    
    (update-user-stats tx-sender true)
    (ok { state: new-state, score: collapse-score })
  )
)

(define-public (batch-collapse (message-ids (list 20 uint)))
  (ok (map collapse-observation message-ids))
)

(define-public (update-message-priority (message-id uint) (new-priority uint))
  (let
    (
      (message (unwrap! (map-get? messages { message-id: message-id }) ERR-NOT-FOUND))
    )
    (asserts! (is-eq (get sender message) tx-sender) ERR-UNAUTHORIZED)
    (asserts! (is-eq (get state message) STATE-SUPERPOSITION) ERR-ALREADY-PROCESSED)
    (asserts! (validate-priority new-priority) ERR-INVALID-PRIORITY)
    
    (map-set messages
      { message-id: message-id }
      (merge message { priority: new-priority })
    )
    (ok true)
  )
)

;; Read-Only Functions
(define-read-only (get-message (message-id uint))
  (map-get? messages { message-id: message-id })
)

(define-read-only (get-message-metadata (message-id uint))
  (map-get? message-metadata { message-id: message-id })
)

(define-read-only (get-message-state (message-id uint))
  (match (map-get? messages { message-id: message-id })
    message (ok (get state message))
    ERR-NOT-FOUND
  )
)

(define-read-only (calculate-expected-state (message-id uint))
  (match (map-get? messages { message-id: message-id })
    message 
      (let
        (
          (score (calculate-collapse-score 
            (get priority message) 
            (get urgency-score message) 
            (get context-score message)
          ))
        )
        (ok {
          expected-state: (if (>= score THRESHOLD-IMMEDIATE)
                            STATE-HANDLED
                            (if (<= score THRESHOLD-ARCHIVE)
                                STATE-ARCHIVED
                                STATE-HANDLED)),
          confidence-score: score
        })
      )
    ERR-NOT-FOUND
  )
)

(define-read-only (get-user-statistics (user principal))
  (map-get? user-statistics { user: user })
)

(define-read-only (get-global-statistics)
  (ok {
    total-messages: (var-get total-messages),
    total-handled: (var-get total-handled),
    total-archived: (var-get total-archived),
    messages-in-superposition: (- (var-get total-messages) 
                                  (+ (var-get total-handled) (var-get total-archived)))
  })
)

(define-read-only (is-in-superposition (message-id uint))
  (match (map-get? messages { message-id: message-id })
    message (ok (is-eq (get state message) STATE-SUPERPOSITION))
    ERR-NOT-FOUND
  )
)

(define-read-only (get-contract-owner)
  (ok (var-get contract-owner))
)

