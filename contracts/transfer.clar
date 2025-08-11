;; Transferium Protocol - Digital Value Transfer Framework
;; Advanced atomic transaction management with comprehensive validation

;; Protocol error definitions
(define-constant ERR-ACCESS-DENIED (err u100))
(define-constant ERR-INVALID-OPERATION (err u101))
(define-constant ERR-OPERATION-EXISTS (err u102))
(define-constant ERR-OPERATION-NOT-FOUND (err u103))
(define-constant ERR-INSUFFICIENT-BALANCE (err u104))
(define-constant ERR-OPERATION-EXPIRED (err u105))
(define-constant ERR-INVALID-INPUT (err u106))

;; Protocol configuration constants
(define-constant PROTOCOL-OWNER tx-sender)
(define-constant MAX-OPERATION-LIFETIME u500) ;; Block height limit for operation validity
(define-constant BASE-PROTOCOL-FEE u10)
(define-constant MAX-TRANSFER-CAPACITY u1000000) ;; Maximum transferable amount
(define-constant MIN-TRANSFER-UNIT u1) ;; Minimum atomic unit

;; Operation registry structure
(define-map value-operations
  { 
    origin: principal,
    destination: principal,
    operation-hash: uint 
  }
  { 
    capacity: uint,
    protocol-fee: uint,
    initiated-height: uint,
    operation-state: (string-ascii 20)
  }
)

;; Protocol state management
(define-data-var total-operations uint u0)
(define-data-var protocol-fee uint BASE-PROTOCOL-FEE)
(define-data-var treasury-vault principal tx-sender)

;; Comprehensive operation validation framework
(define-private (validate-operation-parameters
  (origin principal)
  (destination principal)
  (capacity uint)
)
  (begin
    ;; Validate principals integrity
    (asserts! (and 
      (not (is-eq origin PROTOCOL-OWNER))
      (not (is-eq origin tx-sender))
      (not (is-eq destination PROTOCOL-OWNER))
      (not (is-eq destination tx-sender))
    ) ERR-INVALID-INPUT)
    
    ;; Prevent circular operations
    (asserts! (not (is-eq origin destination)) ERR-INVALID-OPERATION)
    
    ;; Validate capacity bounds
    (asserts! 
      (and 
        (>= capacity MIN-TRANSFER-UNIT)
        (<= capacity MAX-TRANSFER-CAPACITY)
      ) 
      ERR-INVALID-OPERATION
    )
    
    (ok true)
  )
)

;; Initialize new value operation
(define-public (forge-operation 
  (destination principal) 
  (capacity uint)
)
  (let 
    (
      (origin tx-sender)
      (current-protocol-fee (var-get protocol-fee))
      (operation-hash (var-get total-operations))
      (treasury-address (var-get treasury-vault))
    )
    ;; Inline parameter validation
    (asserts! (and
      (not (is-eq destination PROTOCOL-OWNER))
      (not (is-eq destination tx-sender))
      (>= capacity MIN-TRANSFER-UNIT)
      (<= capacity MAX-TRANSFER-CAPACITY)
    ) ERR-INVALID-INPUT)
    
    ;; Verify origin balance sufficiency
    (asserts! 
      (>= 
        (stx-get-balance origin) 
        (+ capacity current-protocol-fee)
      ) 
      ERR-INSUFFICIENT-BALANCE
    )
    
    ;; Execute protocol fee collection
    (try! 
      (stx-transfer? 
        current-protocol-fee 
        origin 
        treasury-address
      )
    )
    
    ;; Register operation in protocol
    (map-set value-operations 
      {
        origin: origin, 
        destination: destination, 
        operation-hash: operation-hash
      }
      {
        capacity: capacity,
        protocol-fee: current-protocol-fee,
        initiated-height: block-height,
        operation-state: "pending"
      }
    )
    
    ;; Increment operation counter
    (var-set total-operations (+ operation-hash u1))
    
    (ok operation-hash)
  )
)

;; Execute operation confirmation
(define-public (execute-operation 
  (origin principal)
  (destination principal)
  (operation-hash uint)
)
  (let (
    (operation-data 
      (unwrap! 
        (map-get? value-operations 
          {
            origin: origin, 
            destination: destination, 
            operation-hash: operation-hash
          }
        ) 
        ERR-OPERATION-NOT-FOUND
      )
    )
    (current-block block-height)
  )
    ;; Validate operation parameters
    (asserts! (and
      (not (is-eq origin PROTOCOL-OWNER))
      (not (is-eq origin tx-sender))
      (not (is-eq destination PROTOCOL-OWNER))
      (not (is-eq destination tx-sender))
      (< operation-hash (var-get total-operations))
    ) ERR-INVALID-INPUT)
    
    ;; Verify execution authorization
    (asserts! (is-eq tx-sender destination) ERR-ACCESS-DENIED)
    
    ;; Check operation state and lifetime
    (asserts! 
      (and 
        (is-eq (get operation-state operation-data) "pending")
        (< (- current-block (get initiated-height operation-data)) MAX-OPERATION-LIFETIME)
      ) 
      ERR-OPERATION-EXPIRED
    )
    
    ;; Execute value transfer
    (try! 
      (stx-transfer? 
        (get capacity operation-data)
        origin 
        destination
      )
    )
    
    ;; Update operation state
    (map-set value-operations 
      {
        origin: origin, 
        destination: destination, 
        operation-hash: operation-hash
      }
      (merge operation-data { operation-state: "executed" })
    )
    
    (ok true)
  )
)

;; Terminate pending operation
(define-public (terminate-operation 
  (destination principal)
  (operation-hash uint)
)
  (let (
    (operation-data 
      (unwrap! 
        (map-get? value-operations 
          {
            origin: tx-sender, 
            destination: destination, 
            operation-hash: operation-hash
          }
        ) 
        ERR-OPERATION-NOT-FOUND
      )
    )
  )
    ;; Validate termination parameters
    (asserts! (and
      (not (is-eq destination PROTOCOL-OWNER))
      (not (is-eq destination tx-sender))
      (< operation-hash (var-get total-operations))
    ) ERR-INVALID-INPUT)
    
    ;; Verify operation is terminable
    (asserts! 
      (is-eq (get operation-state operation-data) "pending") 
      ERR-INVALID-OPERATION
    )
    
    ;; Refund protocol fee
    (try! 
      (stx-transfer? 
        (get protocol-fee operation-data)
        (var-get treasury-vault)
        tx-sender
      )
    )
    
    ;; Update operation state
    (map-set value-operations 
      {
        origin: tx-sender, 
        destination: destination, 
        operation-hash: operation-hash
      }
      (merge operation-data { operation-state: "terminated" })
    )
    
    (ok true)
  )
)

;; Query operation data
(define-read-only (get-operation-data 
  (origin principal)
  (destination principal)
  (operation-hash uint)
)
  (map-get? value-operations 
    {
      origin: origin, 
      destination: destination, 
      operation-hash: operation-hash
    }
  )
)

;; Configure protocol fee (owner exclusive)
(define-public (configure-protocol-fee (new-fee uint))
  (begin
    ;; Validate fee bounds
    (asserts! 
      (and 
        (> new-fee u0) 
        (<= new-fee u1000)
      ) 
      ERR-INVALID-INPUT
    )
    
    (asserts! (is-eq tx-sender PROTOCOL-OWNER) ERR-ACCESS-DENIED)
    (var-set protocol-fee new-fee)
    (ok true)
  )
)

;; Configure treasury vault (owner exclusive)
(define-public (configure-treasury-vault (new-vault principal))
  (begin
    ;; Validate vault address
    (asserts! (not (is-eq new-vault PROTOCOL-OWNER)) ERR-INVALID-INPUT)
    
    (asserts! (is-eq tx-sender PROTOCOL-OWNER) ERR-ACCESS-DENIED)
    (var-set treasury-vault new-vault)
    (ok true)
  )
)

;; Protocol status query
(define-read-only (get-protocol-status)
  {
    total-operations: (var-get total-operations),
    current-protocol-fee: (var-get protocol-fee),
    treasury-vault: (var-get treasury-vault),
    protocol-owner: PROTOCOL-OWNER
  }
)