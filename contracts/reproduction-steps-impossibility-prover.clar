;; Reproduction Steps Impossibility Prover
;; This contract ensures bugs only occur on machines that no longer exist
;; by validating reproduction environments against a registry of obsolete configurations

;; Error codes
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-ALREADY-EXISTS (err u101))
(define-constant ERR-NOT-FOUND (err u102))
(define-constant ERR-INVALID-ENVIRONMENT (err u103))
(define-constant ERR-ENVIRONMENT-STILL-EXISTS (err u104))
(define-constant ERR-INVALID-TICKET-ID (err u105))
(define-constant ERR-ALREADY-VALIDATED (err u106))
(define-constant ERR-REPRODUCTION-IMPOSSIBLE (err u107))

;; Contract owner
(define-data-var contract-owner principal tx-sender)
(define-data-var next-ticket-id uint u1)
(define-data-var next-environment-id uint u1)

;; Data structures for bug tickets
(define-map bug-tickets
  { ticket-id: uint }
  {
    reporter: principal,
    title: (string-ascii 256),
    description: (string-utf8 1024),
    environment-id: uint,
    submitted-at-block: uint,
    status: (string-ascii 32),
    reproduction-attempts: uint,
    last-attempt-block: uint,
    impossibility-score: uint
  }
)

;; Registry of obsolete environments
(define-map obsolete-environments
  { environment-id: uint }
  {
    name: (string-ascii 128),
    os-version: (string-ascii 64),
    hardware-config: (string-ascii 256),
    last-known-existence: uint,
    obsolescence-date: uint,
    registered-by: principal,
    certification-level: uint
  }
)

;; Mapping of tickets to environments
(define-map ticket-environment-link
  { ticket-id: uint }
  { environment-id: uint, validated: bool }
)

;; Track reproduction attempts
(define-map reproduction-attempts
  { ticket-id: uint, attempt-number: uint }
  {
    attempted-by: principal,
    attempt-block: uint,
    environment-matched: bool,
    result: (string-ascii 64)
  }
)

;; Environment validation records
(define-map environment-validations
  { environment-id: uint, validator: principal }
  {
    validated-at-block: uint,
    is-obsolete: bool,
    notes: (string-utf8 512)
  }
)

;; Read-only functions

(define-read-only (get-bug-ticket (ticket-id uint))
  (map-get? bug-tickets { ticket-id: ticket-id })
)

(define-read-only (get-environment (environment-id uint))
  (map-get? obsolete-environments { environment-id: environment-id })
)

(define-read-only (get-ticket-environment (ticket-id uint))
  (map-get? ticket-environment-link { ticket-id: ticket-id })
)

(define-read-only (get-reproduction-attempt (ticket-id uint) (attempt-number uint))
  (map-get? reproduction-attempts { ticket-id: ticket-id, attempt-number: attempt-number })
)

(define-read-only (get-environment-validation (environment-id uint) (validator principal))
  (map-get? environment-validations { environment-id: environment-id, validator: validator })
)

(define-read-only (is-environment-obsolete (environment-id uint))
  (match (map-get? obsolete-environments { environment-id: environment-id })
    env-data (ok (> stacks-block-height (get obsolescence-date env-data)))
    (err ERR-NOT-FOUND)
  )
)

(define-read-only (get-ticket-impossibility-score (ticket-id uint))
  (match (map-get? bug-tickets { ticket-id: ticket-id })
    ticket-data (ok (get impossibility-score ticket-data))
    (err ERR-NOT-FOUND)
  )
)

(define-read-only (get-next-ticket-id)
  (ok (var-get next-ticket-id))
)

(define-read-only (get-contract-owner)
  (ok (var-get contract-owner))
)

;; Public functions

(define-public (register-obsolete-environment 
                (name (string-ascii 128))
                (os-version (string-ascii 64))
                (hardware-config (string-ascii 256))
                (last-known-existence uint)
                (certification-level uint))
  (let
    (
      (environment-id (var-get next-environment-id))
    )
    (asserts! (>= last-known-existence u1) ERR-INVALID-ENVIRONMENT)
    (asserts! (<= certification-level u100) ERR-INVALID-ENVIRONMENT)
    
    (map-set obsolete-environments
      { environment-id: environment-id }
      {
        name: name,
        os-version: os-version,
        hardware-config: hardware-config,
        last-known-existence: last-known-existence,
        obsolescence-date: stacks-block-height,
        registered-by: tx-sender,
        certification-level: certification-level
      }
    )
    
    (var-set next-environment-id (+ environment-id u1))
    (ok environment-id)
  )
)

(define-public (submit-bug-report
                (title (string-ascii 256))
                (description (string-utf8 1024))
                (environment-id uint))
  (let
    (
      (ticket-id (var-get next-ticket-id))
    )
    ;; Verify environment exists and is obsolete
    (asserts! (is-some (map-get? obsolete-environments { environment-id: environment-id })) ERR-NOT-FOUND)
    
    (map-set bug-tickets
      { ticket-id: ticket-id }
      {
        reporter: tx-sender,
        title: title,
        description: description,
        environment-id: environment-id,
        submitted-at-block: stacks-block-height,
        status: "investigating",
        reproduction-attempts: u0,
        last-attempt-block: u0,
        impossibility-score: u50
      }
    )
    
    (map-set ticket-environment-link
      { ticket-id: ticket-id }
      { environment-id: environment-id, validated: false }
    )
    
    (var-set next-ticket-id (+ ticket-id u1))
    (ok ticket-id)
  )
)

(define-public (attempt-reproduction (ticket-id uint) (has-environment bool))
  (let
    (
      (ticket (unwrap! (map-get? bug-tickets { ticket-id: ticket-id }) ERR-NOT-FOUND))
      (current-attempts (get reproduction-attempts ticket))
      (new-attempt-number (+ current-attempts u1))
      (env-link (unwrap! (map-get? ticket-environment-link { ticket-id: ticket-id }) ERR-NOT-FOUND))
      (environment-id (get environment-id env-link))
    )
    
    ;; Record the attempt
    (map-set reproduction-attempts
      { ticket-id: ticket-id, attempt-number: new-attempt-number }
      {
        attempted-by: tx-sender,
        attempt-block: stacks-block-height,
        environment-matched: has-environment,
        result: (if has-environment "impossible-env-exists" "impossible-no-env")
      }
    )
    
    ;; Update ticket with attempt information
    (map-set bug-tickets
      { ticket-id: ticket-id }
      (merge ticket {
        reproduction-attempts: new-attempt-number,
        last-attempt-block: stacks-block-height,
        impossibility-score: (if has-environment u25 (+ (get impossibility-score ticket) u10))
      })
    )
    
    (ok new-attempt-number)
  )
)

(define-public (validate-environment-obsolescence
                (environment-id uint)
                (notes (string-utf8 512)))
  (let
    (
      (env (unwrap! (map-get? obsolete-environments { environment-id: environment-id }) ERR-NOT-FOUND))
    )
    ;; Check if already validated by this validator
    (asserts! (is-none (map-get? environment-validations 
                                 { environment-id: environment-id, validator: tx-sender }))
              ERR-ALREADY-VALIDATED)
    
    (map-set environment-validations
      { environment-id: environment-id, validator: tx-sender }
      {
        validated-at-block: stacks-block-height,
        is-obsolete: true,
        notes: notes
      }
    )
    
    (ok true)
  )
)

(define-public (update-ticket-status (ticket-id uint) (new-status (string-ascii 32)))
  (let
    (
      (ticket (unwrap! (map-get? bug-tickets { ticket-id: ticket-id }) ERR-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get reporter ticket)) ERR-NOT-AUTHORIZED)
    
    (map-set bug-tickets
      { ticket-id: ticket-id }
      (merge ticket { status: new-status })
    )
    
    (ok true)
  )
)

(define-public (increment-impossibility-score (ticket-id uint) (increment uint))
  (let
    (
      (ticket (unwrap! (map-get? bug-tickets { ticket-id: ticket-id }) ERR-NOT-FOUND))
      (current-score (get impossibility-score ticket))
    )
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    
    (map-set bug-tickets
      { ticket-id: ticket-id }
      (merge ticket { impossibility-score: (+ current-score increment) })
    )
    
    (ok (+ current-score increment))
  )
)

;; Admin functions

(define-public (transfer-ownership (new-owner principal))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    (var-set contract-owner new-owner)
    (ok true)
  )
)

;; title: reproduction-steps-impossibility-prover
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

