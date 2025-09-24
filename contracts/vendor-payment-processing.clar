;; Vendor Payment Processing System
;; Automated vendor payment system with purchase order matching and approval workflows
;; Match invoices to purchase orders and automate vendor payment approvals

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u401))
(define-constant ERR_NOT_FOUND (err u404))
(define-constant ERR_ALREADY_EXISTS (err u409))
(define-constant ERR_INVALID_INPUT (err u400))
(define-constant ERR_INSUFFICIENT_FUNDS (err u402))
(define-constant ERR_INVALID_STATUS (err u410))
(define-constant ERR_APPROVAL_REQUIRED (err u411))
(define-constant ERR_PAYMENT_FAILED (err u403))

;; Purchase Order Status Constants
(define-constant PO_CREATED u1)
(define-constant PO_APPROVED u2)
(define-constant PO_DELIVERED u3)
(define-constant PO_INVOICED u4)
(define-constant PO_PAID u5)
(define-constant PO_CANCELLED u6)

;; Invoice Status Constants
(define-constant INVOICE_SUBMITTED u1)
(define-constant INVOICE_MATCHED u2)
(define-constant INVOICE_APPROVED u3)
(define-constant INVOICE_PAID u4)
(define-constant INVOICE_REJECTED u5)
(define-constant INVOICE_DISPUTED u6)

;; Payment Status Constants
(define-constant PAYMENT_PENDING u1)
(define-constant PAYMENT_APPROVED u2)
(define-constant PAYMENT_PROCESSED u3)
(define-constant PAYMENT_COMPLETED u4)
(define-constant PAYMENT_FAILED u5)

;; Data Variables
(define-data-var next-vendor-id uint u1)
(define-data-var next-po-id uint u1)
(define-data-var next-invoice-id uint u1)
(define-data-var next-payment-id uint u1)
(define-data-var total-vendors uint u0)
(define-data-var total-pos uint u0)
(define-data-var total-invoices uint u0)
(define-data-var total-payments uint u0)
(define-data-var total-payment-volume uint u0)

;; Data Maps

;; Vendor registry
(define-map vendors
  { vendor-id: uint }
  {
    vendor-principal: principal,
    name: (string-ascii 100),
    email: (string-ascii 100),
    tax-id: (string-ascii 50),
    payment-terms: uint,
    verified: bool,
    active: bool,
    registration-date: uint,
    total-orders: uint,
    total-payments: uint
  }
)

;; Purchase orders
(define-map purchase-orders
  { po-id: uint }
  {
    buyer: principal,
    vendor-id: uint,
    po-number: (string-ascii 50),
    description: (string-ascii 500),
    amount: uint,
    currency: (string-ascii 10),
    delivery-date: uint,
    status: uint,
    created-date: uint,
    approved-by: (optional principal),
    approval-date: (optional uint)
  }
)

;; Invoices
(define-map invoices
  { invoice-id: uint }
  {
    vendor-id: uint,
    po-id: uint,
    invoice-number: (string-ascii 50),
    amount: uint,
    tax-amount: uint,
    total-amount: uint,
    description: (string-ascii 500),
    submission-date: uint,
    due-date: uint,
    status: uint,
    matched: bool,
    approved-by: (optional principal),
    approval-date: (optional uint)
  }
)

;; Payments
(define-map payments
  { payment-id: uint }
  {
    invoice-id: uint,
    vendor-id: uint,
    po-id: uint,
    amount: uint,
    payment-method: (string-ascii 50),
    status: uint,
    scheduled-date: uint,
    processed-date: (optional uint),
    processed-by: (optional principal),
    transaction-hash: (optional (string-ascii 100))
  }
)

;; Approvers registry
(define-map approvers
  { approver: principal }
  {
    name: (string-ascii 100),
    approval-limit: uint,
    active: bool,
    total-approvals: uint,
    registration-date: uint
  }
)

;; Vendor-Principal mapping
(define-map vendor-principals
  { principal: principal }
  { vendor-id: uint }
)

;; Payment matching records
(define-map matching-records
  { po-id: uint, invoice-id: uint }
  {
    matched-by: principal,
    match-date: uint,
    po-amount: uint,
    invoice-amount: uint,
    variance: uint,
    auto-matched: bool
  }
)

;; Approval history
(define-map approval-history
  { approval-id: uint }
  {
    document-type: (string-ascii 20),
    document-id: uint,
    approver: principal,
    action: (string-ascii 20),
    comments: (string-ascii 500),
    approval-date: uint
  }
)

;; Private Functions

;; Calculate payment due date based on terms
(define-private (calculate-due-date (invoice-date uint) (payment-terms uint))
  (+ invoice-date (* payment-terms u144)) ;; Assuming ~144 blocks per day
)

;; Check if amounts match within tolerance
(define-private (amounts-match (amount1 uint) (amount2 uint) (tolerance uint))
  (let ((difference (if (> amount1 amount2) (- amount1 amount2) (- amount2 amount1))))
    (<= difference tolerance)
  )
)

;; Check if user has approval authority for amount
(define-private (has-approval-authority (approver principal) (amount uint))
  (match (map-get? approvers { approver: approver })
    approver-data
    (and 
      (get active approver-data)
      (>= (get approval-limit approver-data) amount)
    )
    false
  )
)

;; Update vendor statistics
(define-private (update-vendor-stats (vendor-id uint) (payment-amount uint))
  (match (map-get? vendors { vendor-id: vendor-id })
    vendor-data
    (map-set vendors
      { vendor-id: vendor-id }
      (merge vendor-data {
        total-payments: (+ (get total-payments vendor-data) payment-amount)
      })
    )
    false
  )
)

;; Public Functions

;; Register new vendor
(define-public (register-vendor 
    (name (string-ascii 100))
    (email (string-ascii 100))
    (tax-id (string-ascii 50))
    (payment-terms uint)
  )
  (let (
    (vendor-id (var-get next-vendor-id))
    (vendor-principal tx-sender)
  )
    ;; Validate inputs
    (asserts! (> (len name) u0) ERR_INVALID_INPUT)
    (asserts! (> (len email) u0) ERR_INVALID_INPUT)
    (asserts! (> (len tax-id) u0) ERR_INVALID_INPUT)
    (asserts! (is-none (map-get? vendor-principals { principal: vendor-principal })) ERR_ALREADY_EXISTS)
    
    ;; Register vendor
    (map-set vendors
      { vendor-id: vendor-id }
      {
        vendor-principal: vendor-principal,
        name: name,
        email: email,
        tax-id: tax-id,
        payment-terms: payment-terms,
        verified: false,
        active: true,
        registration-date: stacks-block-height,
        total-orders: u0,
        total-payments: u0
      }
    )
    
    ;; Map principal to vendor ID
    (map-set vendor-principals
      { principal: vendor-principal }
      { vendor-id: vendor-id }
    )
    
    ;; Update counters
    (var-set next-vendor-id (+ vendor-id u1))
    (var-set total-vendors (+ (var-get total-vendors) u1))
    
    (ok vendor-id)
  )
)

;; Verify vendor (admin only)
(define-public (verify-vendor (vendor-id uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (is-some (map-get? vendors { vendor-id: vendor-id })) ERR_NOT_FOUND)
    
    (match (map-get? vendors { vendor-id: vendor-id })
      vendor-data
      (begin
        (map-set vendors
          { vendor-id: vendor-id }
          (merge vendor-data { verified: true })
        )
        (ok true)
      )
      ERR_NOT_FOUND
    )
  )
)

;; Register approver
(define-public (register-approver (approver principal) (name (string-ascii 100)) (approval-limit uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (> (len name) u0) ERR_INVALID_INPUT)
    (asserts! (> approval-limit u0) ERR_INVALID_INPUT)
    (asserts! (is-none (map-get? approvers { approver: approver })) ERR_ALREADY_EXISTS)
    
    (map-set approvers
      { approver: approver }
      {
        name: name,
        approval-limit: approval-limit,
        active: true,
        total-approvals: u0,
        registration-date: stacks-block-height
      }
    )
    
    (ok true)
  )
)

;; Create purchase order
(define-public (create-purchase-order
    (vendor-id uint)
    (po-number (string-ascii 50))
    (description (string-ascii 500))
    (amount uint)
    (currency (string-ascii 10))
    (delivery-date uint)
  )
  (let (
    (po-id (var-get next-po-id))
    (buyer tx-sender)
  )
    ;; Validate inputs
    (asserts! (is-some (map-get? vendors { vendor-id: vendor-id })) ERR_NOT_FOUND)
    (asserts! (> (len po-number) u0) ERR_INVALID_INPUT)
    (asserts! (> (len description) u0) ERR_INVALID_INPUT)
    (asserts! (> amount u0) ERR_INVALID_INPUT)
    (asserts! (> delivery-date stacks-block-height) ERR_INVALID_INPUT)
    
    ;; Create purchase order
    (map-set purchase-orders
      { po-id: po-id }
      {
        buyer: buyer,
        vendor-id: vendor-id,
        po-number: po-number,
        description: description,
        amount: amount,
        currency: currency,
        delivery-date: delivery-date,
        status: PO_CREATED,
        created-date: stacks-block-height,
        approved-by: none,
        approval-date: none
      }
    )
    
    ;; Update vendor order count
    (match (map-get? vendors { vendor-id: vendor-id })
      vendor-data
      (map-set vendors
        { vendor-id: vendor-id }
        (merge vendor-data { total-orders: (+ (get total-orders vendor-data) u1) })
      )
      false
    )
    
    ;; Update counters
    (var-set next-po-id (+ po-id u1))
    (var-set total-pos (+ (var-get total-pos) u1))
    
    (ok po-id)
  )
)

;; Approve purchase order
(define-public (approve-purchase-order (po-id uint))
  (let ((approver tx-sender))
    (match (map-get? purchase-orders { po-id: po-id })
      po-data
      (begin
        (asserts! (is-eq (get status po-data) PO_CREATED) ERR_INVALID_STATUS)
        (asserts! (has-approval-authority approver (get amount po-data)) ERR_UNAUTHORIZED)
        
        ;; Update PO status
        (map-set purchase-orders
          { po-id: po-id }
          (merge po-data {
            status: PO_APPROVED,
            approved-by: (some approver),
            approval-date: (some stacks-block-height)
          })
        )
        
        ;; Update approver stats
        (match (map-get? approvers { approver: approver })
          approver-data
          (map-set approvers
            { approver: approver }
            (merge approver-data { total-approvals: (+ (get total-approvals approver-data) u1) })
          )
          false
        )
        
        (ok true)
      )
      ERR_NOT_FOUND
    )
  )
)

;; Submit invoice
(define-public (submit-invoice
    (po-id uint)
    (invoice-number (string-ascii 50))
    (amount uint)
    (tax-amount uint)
    (description (string-ascii 500))
    (due-date uint)
  )
  (let (
    (invoice-id (var-get next-invoice-id))
    (vendor-principal tx-sender)
    (total-amount (+ amount tax-amount))
  )
    ;; Get vendor ID from principal
    (match (map-get? vendor-principals { principal: vendor-principal })
      vendor-mapping
      (let ((vendor-id (get vendor-id vendor-mapping)))
        ;; Validate PO exists and vendor matches
        (match (map-get? purchase-orders { po-id: po-id })
          po-data
          (begin
            (asserts! (is-eq (get vendor-id po-data) vendor-id) ERR_UNAUTHORIZED)
            (asserts! (is-eq (get status po-data) PO_APPROVED) ERR_INVALID_STATUS)
            (asserts! (> (len invoice-number) u0) ERR_INVALID_INPUT)
            (asserts! (> amount u0) ERR_INVALID_INPUT)
            (asserts! (> due-date stacks-block-height) ERR_INVALID_INPUT)
            
            ;; Create invoice
            (map-set invoices
              { invoice-id: invoice-id }
              {
                vendor-id: vendor-id,
                po-id: po-id,
                invoice-number: invoice-number,
                amount: amount,
                tax-amount: tax-amount,
                total-amount: total-amount,
                description: description,
                submission-date: stacks-block-height,
                due-date: due-date,
                status: INVOICE_SUBMITTED,
                matched: false,
                approved-by: none,
                approval-date: none
              }
            )
            
            ;; Auto-match if amounts are within tolerance
            (let ((tolerance u100)) ;; 1% tolerance
              (if (amounts-match (get amount po-data) total-amount tolerance)
                (begin
                  (map-set invoices
                    { invoice-id: invoice-id }
                    (merge (unwrap! (map-get? invoices { invoice-id: invoice-id }) ERR_NOT_FOUND)
                      { status: INVOICE_MATCHED, matched: true }
                    )
                  )
                  (map-set matching-records
                    { po-id: po-id, invoice-id: invoice-id }
                    {
                      matched-by: vendor-principal,
                      match-date: stacks-block-height,
                      po-amount: (get amount po-data),
                      invoice-amount: total-amount,
                      variance: (if (> (get amount po-data) total-amount) 
                        (- (get amount po-data) total-amount) 
                        (- total-amount (get amount po-data))
                      ),
                      auto-matched: true
                    }
                  )
                )
                false
              )
            )
            
            ;; Update counters
            (var-set next-invoice-id (+ invoice-id u1))
            (var-set total-invoices (+ (var-get total-invoices) u1))
            
            (ok invoice-id)
          )
          ERR_NOT_FOUND
        )
      )
      ERR_UNAUTHORIZED
    )
  )
)

;; Approve invoice payment
(define-public (approve-invoice (invoice-id uint))
  (let ((approver tx-sender))
    (match (map-get? invoices { invoice-id: invoice-id })
      invoice-data
      (begin
        (asserts! (or (is-eq (get status invoice-data) INVOICE_MATCHED) 
                      (is-eq (get status invoice-data) INVOICE_SUBMITTED)) ERR_INVALID_STATUS)
        (asserts! (has-approval-authority approver (get total-amount invoice-data)) ERR_UNAUTHORIZED)
        
        ;; Update invoice status
        (map-set invoices
          { invoice-id: invoice-id }
          (merge invoice-data {
            status: INVOICE_APPROVED,
            approved-by: (some approver),
            approval-date: (some stacks-block-height)
          })
        )
        
        ;; Create payment record
        (let ((payment-id (var-get next-payment-id)))
          (map-set payments
            { payment-id: payment-id }
            {
              invoice-id: invoice-id,
              vendor-id: (get vendor-id invoice-data),
              po-id: (get po-id invoice-data),
              amount: (get total-amount invoice-data),
              payment-method: "ACH",
              status: PAYMENT_PENDING,
              scheduled-date: (calculate-due-date stacks-block-height u30),
              processed-date: none,
              processed-by: none,
              transaction-hash: none
            }
          )
          
          (var-set next-payment-id (+ payment-id u1))
          (var-set total-payments (+ (var-get total-payments) u1))
        )
        
        (ok true)
      )
      ERR_NOT_FOUND
    )
  )
)

;; Process payment (simulate payment processing)
(define-public (process-payment (payment-id uint))
  (let ((processor tx-sender))
    (match (map-get? payments { payment-id: payment-id })
      payment-data
      (begin
        (asserts! (is-eq (get status payment-data) PAYMENT_PENDING) ERR_INVALID_STATUS)
        ;; In a real implementation, this would integrate with payment gateways
        
        ;; Update payment status
        (map-set payments
          { payment-id: payment-id }
          (merge payment-data {
            status: PAYMENT_COMPLETED,
            processed-date: (some stacks-block-height),
            processed-by: (some processor),
            transaction-hash: (some "0x1234567890abcdef") ;; Mock transaction hash
          })
        )
        
        ;; Update invoice status
        (map-set invoices
          { invoice-id: (get invoice-id payment-data) }
          (merge (unwrap! (map-get? invoices { invoice-id: (get invoice-id payment-data) }) ERR_NOT_FOUND)
            { status: INVOICE_PAID }
          )
        )
        
        ;; Update PO status
        (map-set purchase-orders
          { po-id: (get po-id payment-data) }
          (merge (unwrap! (map-get? purchase-orders { po-id: (get po-id payment-data) }) ERR_NOT_FOUND)
            { status: PO_PAID }
          )
        )
        
        ;; Update statistics
        (update-vendor-stats (get vendor-id payment-data) (get amount payment-data))
        (var-set total-payment-volume (+ (var-get total-payment-volume) (get amount payment-data)))
        
        (ok true)
      )
      ERR_NOT_FOUND
    )
  )
)

;; Read-only functions

;; Get vendor details
(define-read-only (get-vendor (vendor-id uint))
  (map-get? vendors { vendor-id: vendor-id })
)

;; Get purchase order details
(define-read-only (get-purchase-order (po-id uint))
  (map-get? purchase-orders { po-id: po-id })
)

;; Get invoice details
(define-read-only (get-invoice (invoice-id uint))
  (map-get? invoices { invoice-id: invoice-id })
)

;; Get payment details
(define-read-only (get-payment (payment-id uint))
  (map-get? payments { payment-id: payment-id })
)

;; Get approver details
(define-read-only (get-approver (approver principal))
  (map-get? approvers { approver: approver })
)

;; Get vendor ID by principal
(define-read-only (get-vendor-id (vendor-principal principal))
  (map-get? vendor-principals { principal: vendor-principal })
)

;; Get matching record
(define-read-only (get-matching-record (po-id uint) (invoice-id uint))
  (map-get? matching-records { po-id: po-id, invoice-id: invoice-id })
)

;; Get contract statistics
(define-read-only (get-contract-stats)
  (ok {
    total-vendors: (var-get total-vendors),
    total-pos: (var-get total-pos),
    total-invoices: (var-get total-invoices),
    total-payments: (var-get total-payments),
    total-payment-volume: (var-get total-payment-volume),
    next-vendor-id: (var-get next-vendor-id),
    next-po-id: (var-get next-po-id),
    next-invoice-id: (var-get next-invoice-id),
    next-payment-id: (var-get next-payment-id)
  })
)

