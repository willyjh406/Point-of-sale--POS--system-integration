;; Point-of-Sale (POS) System with Inventory Management
;; Smart Contract written in Clarity for Stacks blockchain

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_PRODUCT_NOT_FOUND (err u101))
(define-constant ERR_INSUFFICIENT_STOCK (err u102))
(define-constant ERR_INVALID_QUANTITY (err u103))
(define-constant ERR_INVALID_PRICE (err u104))
(define-constant ERR_PRODUCT_ALREADY_EXISTS (err u105))
(define-constant ERR_INVALID_DISCOUNT (err u106))

;; Data Variables
(define-data-var next-product-id uint u1)
(define-data-var next-transaction-id uint u1)
(define-data-var total-revenue uint u0)

;; Data Maps
;; Product structure: {name, price, stock-quantity, category, active}
(define-map products 
  { product-id: uint }
  { 
    name: (string-ascii 50),
    price: uint,
    stock-quantity: uint,
    category: (string-ascii 30),
    active: bool,
    created-at: uint
  }
)

;; Transaction structure for sales records
(define-map transactions
  { transaction-id: uint }
  {
    product-id: uint,
    quantity: uint,
    unit-price: uint,
    total-amount: uint,
    discount: uint,
    timestamp: uint,
    cashier: principal
  }
)

;; Low stock alerts threshold
(define-map low-stock-thresholds
  { product-id: uint }
  { threshold: uint }
)

;; Authorized cashiers/operators
(define-map authorized-cashiers
  { cashier: principal }
  { active: bool, added-at: uint }
)

;; Sales summary by product
(define-map product-sales-summary
  { product-id: uint }
  {
    total-sold: uint,
    total-revenue: uint,
    last-sale: uint
  }
)

;; Public Functions

;; Add a new product to inventory
(define-public (add-product 
  (name (string-ascii 50))
  (price uint)
  (initial-stock uint)
  (category (string-ascii 30))
  (low-stock-threshold uint)
)
  (let 
    (
      (product-id (var-get next-product-id))
    )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (> price u0) ERR_INVALID_PRICE)
    
    ;; Add product
    (map-set products
      { product-id: product-id }
      {
        name: name,
        price: price,
        stock-quantity: initial-stock,
        category: category,
        active: true,
        created-at: stacks-block-height
      }
    )
    
    ;; Set low stock threshold
    (map-set low-stock-thresholds
      { product-id: product-id }
      { threshold: low-stock-threshold }
    )
    
    ;; Initialize sales summary
    (map-set product-sales-summary
      { product-id: product-id }
      {
        total-sold: u0,
        total-revenue: u0,
        last-sale: u0
      }
    )
    
    ;; Increment next product ID
    (var-set next-product-id (+ product-id u1))
    
    (ok product-id)
  )
)

;; Update product information
(define-public (update-product
  (product-id uint)
  (name (string-ascii 50))
  (price uint)
  (category (string-ascii 30))
)
  (let
    (
      (product (unwrap! (map-get? products { product-id: product-id }) ERR_PRODUCT_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (> price u0) ERR_INVALID_PRICE)
    
    (map-set products
      { product-id: product-id }
      (merge product {
        name: name,
        price: price,
        category: category
      })
    )
    
    (ok true)
  )
)

;; Restock inventory
(define-public (restock-product (product-id uint) (quantity uint))
  (let
    (
      (product (unwrap! (map-get? products { product-id: product-id }) ERR_PRODUCT_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (> quantity u0) ERR_INVALID_QUANTITY)
    
    (map-set products
      { product-id: product-id }
      (merge product {
        stock-quantity: (+ (get stock-quantity product) quantity)
      })
    )
    
    (ok (+ (get stock-quantity product) quantity))
  )
)

;; Process a sale
(define-public (process-sale 
  (product-id uint) 
  (quantity uint)
  (discount uint)
)
  (let
    (
      (product (unwrap! (map-get? products { product-id: product-id }) ERR_PRODUCT_NOT_FOUND))
      (transaction-id (var-get next-transaction-id))
      (unit-price (get price product))
      (subtotal (* unit-price quantity))
      (discount-amount (/ (* subtotal discount) u100))
      (total-amount (- subtotal discount-amount))
      (current-stock (get stock-quantity product))
      (sales-summary (default-to 
        { total-sold: u0, total-revenue: u0, last-sale: u0 }
        (map-get? product-sales-summary { product-id: product-id })
      ))
    )
    
    ;; Validate transaction
    (asserts! (or (is-eq tx-sender CONTRACT_OWNER) 
                  (is-authorized-cashier tx-sender)) ERR_UNAUTHORIZED)
    (asserts! (> quantity u0) ERR_INVALID_QUANTITY)
    (asserts! (>= current-stock quantity) ERR_INSUFFICIENT_STOCK)
    (asserts! (get active product) ERR_PRODUCT_NOT_FOUND)
    (asserts! (<= discount u100) ERR_INVALID_DISCOUNT)
    
    ;; Update stock
    (map-set products
      { product-id: product-id }
      (merge product {
        stock-quantity: (- current-stock quantity)
      })
    )
    
    ;; Record transaction
    (map-set transactions
      { transaction-id: transaction-id }
      {
        product-id: product-id,
        quantity: quantity,
        unit-price: unit-price,
        total-amount: total-amount,
        discount: discount,
        timestamp: stacks-block-height,
        cashier: tx-sender
      }
    )
    
    ;; Update sales summary
    (map-set product-sales-summary
      { product-id: product-id }
      {
        total-sold: (+ (get total-sold sales-summary) quantity),
        total-revenue: (+ (get total-revenue sales-summary) total-amount),
        last-sale: stacks-block-height
      }
    )
    
    ;; Update total revenue
    (var-set total-revenue (+ (var-get total-revenue) total-amount))
    
    ;; Increment transaction ID
    (var-set next-transaction-id (+ transaction-id u1))
    
    (ok {
      transaction-id: transaction-id,
      total-amount: total-amount,
      remaining-stock: (- current-stock quantity)
    })
  )
)

;; Add authorized cashier
(define-public (add-cashier (cashier principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    
    (map-set authorized-cashiers
      { cashier: cashier }
      { active: true, added-at: stacks-block-height }
    )
    
    (ok true)
  )
)

;; Remove cashier authorization
(define-public (remove-cashier (cashier principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    
    (map-set authorized-cashiers
      { cashier: cashier }
      { active: false, added-at: stacks-block-height }
    )
    
    (ok true)
  )
)

;; Deactivate product
(define-public (deactivate-product (product-id uint))
  (let
    (
      (product (unwrap! (map-get? products { product-id: product-id }) ERR_PRODUCT_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    
    (map-set products
      { product-id: product-id }
      (merge product { active: false })
    )
    
    (ok true)
  )
)

;; Read-only Functions

;; Get product details
(define-read-only (get-product (product-id uint))
  (map-get? products { product-id: product-id })
)

;; Get transaction details
(define-read-only (get-transaction (transaction-id uint))
  (map-get? transactions { transaction-id: transaction-id })
)

;; Check if product is low on stock
(define-read-only (is-low-stock (product-id uint))
  (let
    (
      (product (map-get? products { product-id: product-id }))
      (threshold-data (map-get? low-stock-thresholds { product-id: product-id }))
    )
    (match product
      product-data
        (match threshold-data
          threshold-info
            (<= (get stock-quantity product-data) (get threshold threshold-info))
          false
        )
      false
    )
  )
)

;; Get current stock level
(define-read-only (get-stock-level (product-id uint))
  (let
    (
      (product (map-get? products { product-id: product-id }))
    )
    (match product
      product-data (some (get stock-quantity product-data))
      none
    )
  )
)

;; Check if user is authorized cashier
(define-read-only (is-authorized-cashier (cashier principal))
  (let
    (
      (auth-data (map-get? authorized-cashiers { cashier: cashier }))
    )
    (match auth-data
      data (get active data)
      false
    )
  )
)

;; Get product sales summary
(define-read-only (get-sales-summary (product-id uint))
  (map-get? product-sales-summary { product-id: product-id })
)

;; Get total revenue
(define-read-only (get-total-revenue)
  (var-get total-revenue)
)

;; Get next product ID (for frontend reference)
(define-read-only (get-next-product-id)
  (var-get next-product-id)
)

;; Get next transaction ID (for frontend reference)
(define-read-only (get-next-transaction-id)
  (var-get next-transaction-id)
)

;; Get low stock threshold
(define-read-only (get-low-stock-threshold (product-id uint))
  (map-get? low-stock-thresholds { product-id: product-id })
)

;; Check if product exists and is active
(define-read-only (is-product-active (product-id uint))
  (let
    (
      (product (map-get? products { product-id: product-id }))
    )
    (match product
      product-data (get active product-data)
      false
    )
  )
)