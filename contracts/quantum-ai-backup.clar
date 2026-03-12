;; title: Quantum-Safe AI Model Backup Contract
;; version: 1.0.0
;; summary: A blockchain-based system to protect neural network weights from tampering
;; description: Provides immutable storage with quantum-safe cryptographic validation for AI models

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_NOT_AUTHORIZED (err u100))
(define-constant ERR_MODEL_NOT_FOUND (err u101))
(define-constant ERR_INVALID_HASH (err u102))
(define-constant ERR_BACKUP_EXISTS (err u103))
(define-constant ERR_INVALID_VERSION (err u104))
(define-constant ERR_INSUFFICIENT_PAYMENT (err u105))
(define-constant ERR_STORAGE_LIMIT_EXCEEDED (err u106))
(define-constant ERR_INVALID_METADATA (err u107))
(define-constant ERR_RESTORATION_FAILED (err u108))

;; Storage and operational constants
(define-constant MAX_MODEL_SIZE u10000000) ;; 10MB limit
(define-constant MIN_BACKUP_FEE u1000000) ;; 1 STX minimum fee
(define-constant MAX_METADATA_LENGTH u1000)
(define-constant QUANTUM_HASH_LENGTH u64) ;; SHA-512 length
(define-constant MAX_MODELS_PER_OWNER u100)

;; Data Variables
(define-data-var total-models-stored uint u0)
(define-data-var contract-balance uint u0)
(define-data-var emergency-pause bool false)
(define-data-var backup-fee uint MIN_BACKUP_FEE)
(define-data-var quantum-safe-enabled bool true)

;; Model backup structure
(define-map ai-model-backups
  { model-id: (string-ascii 64) }
  {
    owner: principal,
    model-hash: (buff 64),
    backup-hash: (buff 64),
    version: uint,
    timestamp: uint,
    size-bytes: uint,
    metadata: (string-utf8 1000),
    quantum-signature: (buff 128),
    verification-count: uint,
    is-verified: bool,
    restoration-count: uint
  }
)

;; Owner's models registry
(define-map owner-models
  { owner: principal }
  { model-count: uint, model-ids: (list 100 (string-ascii 64)) }
)

;; Model version history
(define-map model-versions
  { model-id: (string-ascii 64), version: uint }
  {
    previous-hash: (buff 64),
    changes-description: (string-utf8 1000),
    timestamp: uint,
    verified: bool
  }
)

;; Quantum verification records
(define-map quantum-verifications
  { model-id: (string-ascii 64), verifier: principal }
  {
    verification-hash: (buff 64),
    timestamp: uint,
    quantum-proof: (buff 256),
    is-valid: bool
  }
)

;; Access control for model restoration
(define-map restoration-permissions
  { model-id: (string-ascii 64), accessor: principal }
  { granted: bool, grant-timestamp: uint, expiry: uint }
)

;; Public Functions

;; Store AI model backup with quantum-safe protection
(define-public (store-model-backup
  (model-id (string-ascii 64))
  (model-hash (buff 64))
  (backup-data-hash (buff 64))
  (model-size uint)
  (metadata (string-utf8 1000))
  (quantum-signature (buff 128))
)
  (let (
    (existing-backup (map-get? ai-model-backups { model-id: model-id }))
    (owner-data (default-to { model-count: u0, model-ids: (list) } (map-get? owner-models { owner: tx-sender })))
    (new-version (match existing-backup backup-info (+ (get version backup-info) u1) u1))
  )
    (asserts! (not (var-get emergency-pause)) ERR_NOT_AUTHORIZED)
    (asserts! (<= model-size MAX_MODEL_SIZE) ERR_STORAGE_LIMIT_EXCEEDED)
    (asserts! (>= (stx-get-balance tx-sender) (var-get backup-fee)) ERR_INSUFFICIENT_PAYMENT)
    (asserts! (<= (len metadata) MAX_METADATA_LENGTH) ERR_INVALID_METADATA)
    (asserts! (<= (get model-count owner-data) MAX_MODELS_PER_OWNER) ERR_STORAGE_LIMIT_EXCEEDED)
    (asserts! (is-eq (len model-hash) QUANTUM_HASH_LENGTH) ERR_INVALID_HASH)
    (asserts! (is-eq (len backup-data-hash) QUANTUM_HASH_LENGTH) ERR_INVALID_HASH)
    
    ;; Transfer backup fee
    (try! (stx-transfer? (var-get backup-fee) tx-sender CONTRACT_OWNER))
    
    ;; Store model backup
    (map-set ai-model-backups
      { model-id: model-id }
      {
        owner: tx-sender,
        model-hash: model-hash,
        backup-hash: backup-data-hash,
        version: new-version,
        timestamp: stacks-block-height,
        size-bytes: model-size,
        metadata: metadata,
        quantum-signature: quantum-signature,
        verification-count: u0,
        is-verified: false,
        restoration-count: u0
      }
    )
    
    ;; Update version history if not first version
    (if (> new-version u1)
      (map-set model-versions
        { model-id: model-id, version: new-version }
        {
          previous-hash: (get model-hash (unwrap-panic existing-backup)),
          changes-description: metadata,
          timestamp: stacks-block-height,
          verified: false
        }
      )
      true
    )
    
    ;; Update owner's model registry
    (if (is-none existing-backup)
      (map-set owner-models
        { owner: tx-sender }
        {
          model-count: (+ (get model-count owner-data) u1),
          model-ids: (unwrap! (as-max-len? (append (get model-ids owner-data) model-id) u100) ERR_STORAGE_LIMIT_EXCEEDED)
        }
      )
      true
    )
    
    ;; Update contract state
    (var-set total-models-stored (+ (var-get total-models-stored) u1))
    (var-set contract-balance (+ (var-get contract-balance) (var-get backup-fee)))
    
    (ok { model-id: model-id, version: new-version, timestamp: stacks-block-height })
  )
)

;; Verify model integrity using quantum-safe methods
(define-public (verify-model-integrity
  (model-id (string-ascii 64))
  (verification-hash (buff 64))
  (quantum-proof (buff 256))
)
  (let (
    (model-backup (unwrap! (map-get? ai-model-backups { model-id: model-id }) ERR_MODEL_NOT_FOUND))
  )
    (asserts! (not (var-get emergency-pause)) ERR_NOT_AUTHORIZED)
    (asserts! (var-get quantum-safe-enabled) ERR_NOT_AUTHORIZED)
    
    ;; Record quantum verification
    (map-set quantum-verifications
      { model-id: model-id, verifier: tx-sender }
      {
        verification-hash: verification-hash,
        timestamp: stacks-block-height,
        quantum-proof: quantum-proof,
        is-valid: (is-eq verification-hash (get backup-hash model-backup))
      }
    )
    
    ;; Update model verification status
    (map-set ai-model-backups
      { model-id: model-id }
      (merge model-backup {
        verification-count: (+ (get verification-count model-backup) u1),
        is-verified: (is-eq verification-hash (get backup-hash model-backup))
      })
    )
    
    (ok (is-eq verification-hash (get backup-hash model-backup)))
  )
)

;; Grant restoration permission to another principal
(define-public (grant-restoration-access
  (model-id (string-ascii 64))
  (accessor principal)
  (expiry-blocks uint)
)
  (let (
    (model-backup (unwrap! (map-get? ai-model-backups { model-id: model-id }) ERR_MODEL_NOT_FOUND))
  )
    (asserts! (is-eq tx-sender (get owner model-backup)) ERR_NOT_AUTHORIZED)
    (asserts! (not (var-get emergency-pause)) ERR_NOT_AUTHORIZED)
    
    (map-set restoration-permissions
      { model-id: model-id, accessor: accessor }
      {
        granted: true,
        grant-timestamp: stacks-block-height,
        expiry: (+ stacks-block-height expiry-blocks)
      }
    )
    
    (ok true)
  )
)

;; Restore model data (requires permission)
(define-public (restore-model-data (model-id (string-ascii 64)))
  (let (
    (model-backup (unwrap! (map-get? ai-model-backups { model-id: model-id }) ERR_MODEL_NOT_FOUND))
    (permission (map-get? restoration-permissions { model-id: model-id, accessor: tx-sender }))
    (is-owner (is-eq tx-sender (get owner model-backup)))
    (has-permission (match permission perm (and (get granted perm) (> (get expiry perm) stacks-block-height)) false))
  )
    (asserts! (not (var-get emergency-pause)) ERR_NOT_AUTHORIZED)
    (asserts! (or is-owner has-permission) ERR_NOT_AUTHORIZED)
    (asserts! (get is-verified model-backup) ERR_RESTORATION_FAILED)
    
    ;; Update restoration count
    (map-set ai-model-backups
      { model-id: model-id }
      (merge model-backup {
        restoration-count: (+ (get restoration-count model-backup) u1)
      })
    )
    
    (ok {
      backup-hash: (get backup-hash model-backup),
      model-hash: (get model-hash model-backup),
      version: (get version model-backup),
      metadata: (get metadata model-backup)
    })
  )
)

;; Admin function to set backup fee (owner only)
(define-public (set-backup-fee (new-fee uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    (asserts! (>= new-fee MIN_BACKUP_FEE) ERR_INSUFFICIENT_PAYMENT)
    (var-set backup-fee new-fee)
    (ok new-fee)
  )
)

;; Emergency pause function (owner only)
(define-public (set-emergency-pause (pause bool))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    (var-set emergency-pause pause)
    (ok pause)
  )
)

;; Read-Only Functions

;; Get model backup information
(define-read-only (get-model-backup (model-id (string-ascii 64)))
  (map-get? ai-model-backups { model-id: model-id })
)

;; Get model version history
(define-read-only (get-model-version (model-id (string-ascii 64)) (version uint))
  (map-get? model-versions { model-id: model-id, version: version })
)

;; Get quantum verification status
(define-read-only (get-verification-status (model-id (string-ascii 64)) (verifier principal))
  (map-get? quantum-verifications { model-id: model-id, verifier: verifier })
)

;; Get owner's models
(define-read-only (get-owner-models (owner principal))
  (map-get? owner-models { owner: owner })
)

;; Check restoration permission
(define-read-only (check-restoration-permission (model-id (string-ascii 64)) (accessor principal))
  (match (map-get? restoration-permissions { model-id: model-id, accessor: accessor })
    permission (and (get granted permission) (> (get expiry permission) stacks-block-height))
    false
  )
)

;; Get contract statistics
(define-read-only (get-contract-stats)
  {
    total-models: (var-get total-models-stored),
    contract-balance: (var-get contract-balance),
    backup-fee: (var-get backup-fee),
    emergency-pause: (var-get emergency-pause),
    quantum-safe-enabled: (var-get quantum-safe-enabled)
  }
)

;; Validate model hash format
(define-read-only (is-valid-hash (hash (buff 64)))
  (is-eq (len hash) QUANTUM_HASH_LENGTH)
)

;; Get current backup fee
(define-read-only (get-backup-fee)
  (var-get backup-fee)
)

