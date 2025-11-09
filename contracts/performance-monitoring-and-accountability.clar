;; Performance Monitoring and Accountability Contract
;; Tracks emergency response performance and enables community oversight

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-unauthorized (err u202))
(define-constant err-invalid-rating (err u203))
(define-constant err-already-rated (err u204))
(define-constant err-insufficient-balance (err u205))

;; Performance thresholds (in blocks/minutes)
(define-constant excellent-response-time u5)
(define-constant good-response-time u10)
(define-constant acceptable-response-time u15)

;; Reputation token amounts
(define-constant reward-excellent u100)
(define-constant reward-good u50)
(define-constant reward-acceptable u25)
(define-constant penalty-poor u50)

;; Data Variables
(define-data-var next-incident-id uint u1)
(define-data-var next-report-id uint u1)
(define-data-var total-incidents uint u0)
(define-data-var total-reputation-distributed uint u0)

;; Data Maps

;; Complete Incident Timeline
(define-map incident-timelines
  { incident-id: uint }
  {
    emergency-type: uint,
    call-received: uint,
    dispatch-time: uint,
    arrival-time: uint,
    scene-departure: (optional uint),
    hospital-arrival: (optional uint),
    incident-closed: (optional uint),
    responding-unit: principal,
    location-lat: int,
    location-lon: int,
    outcome: uint,
    total-response-time: uint
  }
)

;; Response Performance Metrics by Unit
(define-map unit-performance
  { unit-operator: principal }
  {
    total-responses: uint,
    average-response-time: uint,
    excellent-count: uint,
    good-count: uint,
    acceptable-count: uint,
    poor-count: uint,
    reputation-score: uint,
    total-rewards: uint,
    last-updated: uint
  }
)

;; Neighborhood Performance Statistics
(define-map neighborhood-stats
  { zone-id: uint }
  {
    total-incidents: uint,
    average-response-time: uint,
    fastest-response: uint,
    slowest-response: uint,
    last-incident: uint,
    incidents-by-type: { medical: uint, fire: uint, police: uint, multi: uint }
  }
)

;; Public Performance Dashboard Data
(define-map department-metrics
  { department-id: uint }
  {
    department-name: (string-ascii 50),
    total-calls: uint,
    average-response-time: uint,
    target-response-time: uint,
    performance-rating: uint,
    last-updated: uint
  }
)

;; Community Oversight Reports
(define-map community-reports
  { report-id: uint }
  {
    incident-id: uint,
    reporter: principal,
    report-timestamp: uint,
    rating: uint,
    comments: (string-ascii 500),
    verified: bool,
    responder-reply: (optional (string-ascii 500))
  }
)

;; Reputation Token Balances
(define-map reputation-balances
  { holder: principal }
  { balance: uint }
)

;; Incident Rating Tracking (prevent duplicate ratings)
(define-map incident-ratings
  { incident-id: uint, rater: principal }
  { has-rated: bool }
)

;; Systemic Issue Tracking
(define-map systemic-issues
  { issue-id: uint }
  {
    issue-type: (string-ascii 100),
    zone-affected: uint,
    severity: uint,
    identified-date: uint,
    resolved: bool,
    description: (string-ascii 300)
  }
)

;; Read-only functions

(define-read-only (get-incident-timeline (incident-id uint))
  (map-get? incident-timelines { incident-id: incident-id })
)

(define-read-only (get-unit-performance (operator principal))
  (map-get? unit-performance { unit-operator: operator })
)

(define-read-only (get-neighborhood-stats (zone-id uint))
  (map-get? neighborhood-stats { zone-id: zone-id })
)

(define-read-only (get-department-metrics (department-id uint))
  (map-get? department-metrics { department-id: department-id })
)

(define-read-only (get-community-report (report-id uint))
  (map-get? community-reports { report-id: report-id })
)

(define-read-only (get-reputation-balance (holder principal))
  (default-to u0
    (get balance (map-get? reputation-balances { holder: holder }))
  )
)

(define-read-only (get-total-incidents)
  (var-get total-incidents)
)

(define-read-only (calculate-performance-rating (response-time uint))
  (if (<= response-time excellent-response-time)
    u5
    (if (<= response-time good-response-time)
      u4
      (if (<= response-time acceptable-response-time)
        u3
        u2
      )
    )
  )
)

(define-read-only (has-user-rated (incident-id uint) (rater principal))
  (default-to false
    (get has-rated (map-get? incident-ratings { incident-id: incident-id, rater: rater }))
  )
)

;; Public functions

;; Record complete incident timeline
(define-public (record-incident-timeline
  (emergency-type uint)
  (call-received uint)
  (dispatch-time uint)
  (arrival-time uint)
  (responding-unit principal)
  (location-lat int)
  (location-lon int)
  (outcome uint)
)
  (let (
    (incident-id (var-get next-incident-id))
    (response-time (- arrival-time call-received))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set incident-timelines
      { incident-id: incident-id }
      {
        emergency-type: emergency-type,
        call-received: call-received,
        dispatch-time: dispatch-time,
        arrival-time: arrival-time,
        scene-departure: none,
        hospital-arrival: none,
        incident-closed: none,
        responding-unit: responding-unit,
        location-lat: location-lat,
        location-lon: location-lon,
        outcome: outcome,
        total-response-time: response-time
      }
    )
    
    (var-set next-incident-id (+ incident-id u1))
    (var-set total-incidents (+ (var-get total-incidents) u1))
    
    ;; Update unit performance
    (try! (update-unit-performance responding-unit response-time))
    
    (ok incident-id)
  )
)

;; Update unit performance metrics
(define-public (update-unit-performance (operator principal) (response-time uint))
  (let (
    (current-perf (default-to
      {
        total-responses: u0,
        average-response-time: u0,
        excellent-count: u0,
        good-count: u0,
        acceptable-count: u0,
        poor-count: u0,
        reputation-score: u100,
        total-rewards: u0,
        last-updated: stacks-block-height
      }
      (map-get? unit-performance { unit-operator: operator })
    ))
    (new-total (+ (get total-responses current-perf) u1))
    (new-avg (/ (+ (* (get average-response-time current-perf) (get total-responses current-perf)) response-time) new-total))
    (rating (calculate-performance-rating response-time))
  )
    (asserts! (or (is-eq tx-sender contract-owner) (is-eq tx-sender operator)) err-unauthorized)
    
    ;; Update performance counts based on rating
    (let (
      (new-excellent (if (is-eq rating u5) (+ (get excellent-count current-perf) u1) (get excellent-count current-perf)))
      (new-good (if (is-eq rating u4) (+ (get good-count current-perf) u1) (get good-count current-perf)))
      (new-acceptable (if (is-eq rating u3) (+ (get acceptable-count current-perf) u1) (get acceptable-count current-perf)))
      (new-poor (if (< rating u3) (+ (get poor-count current-perf) u1) (get poor-count current-perf)))
    )
      (map-set unit-performance
        { unit-operator: operator }
        {
          total-responses: new-total,
          average-response-time: new-avg,
          excellent-count: new-excellent,
          good-count: new-good,
          acceptable-count: new-acceptable,
          poor-count: new-poor,
          reputation-score: (get reputation-score current-perf),
          total-rewards: (get total-rewards current-perf),
          last-updated: stacks-block-height
        }
      )
      
      ;; Award reputation tokens based on performance
      (let (
        (reward-amount (if (<= response-time excellent-response-time)
          reward-excellent
          (if (<= response-time good-response-time)
            reward-good
            (if (<= response-time acceptable-response-time)
              reward-acceptable
              u0
            )
          )
        ))
      )
        (begin
          (if (> reward-amount u0)
            (unwrap-panic (award-reputation-tokens operator reward-amount))
            true
          )
          (ok true)
        )
      )
    )
  )
)

;; Award reputation tokens
(define-public (award-reputation-tokens (recipient principal) (amount uint))
  (let (
    (current-balance (get-reputation-balance recipient))
    (unit-perf (unwrap! (map-get? unit-performance { unit-operator: recipient }) err-not-found))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set reputation-balances
      { holder: recipient }
      { balance: (+ current-balance amount) }
    )
    
    (map-set unit-performance
      { unit-operator: recipient }
      (merge unit-perf {
        reputation-score: (+ (get reputation-score unit-perf) amount),
        total-rewards: (+ (get total-rewards unit-perf) amount)
      })
    )
    
    (var-set total-reputation-distributed (+ (var-get total-reputation-distributed) amount))
    (ok true)
  )
)

;; Update neighborhood statistics
(define-public (update-neighborhood-stats
  (zone-id uint)
  (incident-type uint)
  (response-time uint)
)
  (let (
    (current-stats (default-to
      {
        total-incidents: u0,
        average-response-time: u0,
        fastest-response: u999999,
        slowest-response: u0,
        last-incident: stacks-block-height,
        incidents-by-type: { medical: u0, fire: u0, police: u0, multi: u0 }
      }
      (map-get? neighborhood-stats { zone-id: zone-id })
    ))
    (new-total (+ (get total-incidents current-stats) u1))
    (new-avg (/ (+ (* (get average-response-time current-stats) (get total-incidents current-stats)) response-time) new-total))
    (new-fastest (if (< response-time (get fastest-response current-stats)) response-time (get fastest-response current-stats)))
    (new-slowest (if (> response-time (get slowest-response current-stats)) response-time (get slowest-response current-stats)))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set neighborhood-stats
      { zone-id: zone-id }
      {
        total-incidents: new-total,
        average-response-time: new-avg,
        fastest-response: new-fastest,
        slowest-response: new-slowest,
        last-incident: stacks-block-height,
        incidents-by-type: (get incidents-by-type current-stats)
      }
    )
    (ok true)
  )
)

;; Submit community oversight report
(define-public (submit-community-report
  (incident-id uint)
  (rating uint)
  (comments (string-ascii 500))
)
  (let (
    (report-id (var-get next-report-id))
    (incident (unwrap! (map-get? incident-timelines { incident-id: incident-id }) err-not-found))
  )
    (asserts! (<= rating u5) err-invalid-rating)
    (asserts! (not (has-user-rated incident-id tx-sender)) err-already-rated)
    
    (map-set community-reports
      { report-id: report-id }
      {
        incident-id: incident-id,
        reporter: tx-sender,
        report-timestamp: stacks-block-height,
        rating: rating,
        comments: comments,
        verified: false,
        responder-reply: none
      }
    )
    
    (map-set incident-ratings
      { incident-id: incident-id, rater: tx-sender }
      { has-rated: true }
    )
    
    (var-set next-report-id (+ report-id u1))
    (ok report-id)
  )
)

;; Responder reply to community report
(define-public (reply-to-report (report-id uint) (reply (string-ascii 500)))
  (let (
    (report (unwrap! (map-get? community-reports { report-id: report-id }) err-not-found))
    (incident (unwrap! (map-get? incident-timelines { incident-id: (get incident-id report) }) err-not-found))
  )
    (asserts! (is-eq tx-sender (get responding-unit incident)) err-unauthorized)
    
    (map-set community-reports
      { report-id: report-id }
      (merge report { responder-reply: (some reply) })
    )
    (ok true)
  )
)

;; Update department performance metrics
(define-public (update-department-metrics
  (department-id uint)
  (department-name (string-ascii 50))
  (total-calls uint)
  (average-response-time uint)
  (target-response-time uint)
)
  (let (
    (performance-rating (if (<= average-response-time target-response-time) u5
      (if (<= average-response-time (* target-response-time u2)) u3 u2)
    ))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set department-metrics
      { department-id: department-id }
      {
        department-name: department-name,
        total-calls: total-calls,
        average-response-time: average-response-time,
        target-response-time: target-response-time,
        performance-rating: performance-rating,
        last-updated: stacks-block-height
      }
    )
    (ok true)
  )
)

;; Report systemic issue
(define-public (report-systemic-issue
  (issue-type (string-ascii 100))
  (zone-affected uint)
  (severity uint)
  (description (string-ascii 300))
)
  (let (
    (issue-id (var-get next-incident-id))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set systemic-issues
      { issue-id: issue-id }
      {
        issue-type: issue-type,
        zone-affected: zone-affected,
        severity: severity,
        identified-date: stacks-block-height,
        resolved: false,
        description: description
      }
    )
    (ok issue-id)
  )
)

;; Resolve systemic issue
(define-public (resolve-systemic-issue (issue-id uint))
  (let (
    (issue (unwrap! (map-get? systemic-issues { issue-id: issue-id }) err-not-found))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set systemic-issues
      { issue-id: issue-id }
      (merge issue { resolved: true })
    )
    (ok true)
  )
)

;; Update incident with additional timeline data
(define-public (update-incident-timeline
  (incident-id uint)
  (scene-departure (optional uint))
  (hospital-arrival (optional uint))
  (incident-closed (optional uint))
)
  (let (
    (incident (unwrap! (map-get? incident-timelines { incident-id: incident-id }) err-not-found))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set incident-timelines
      { incident-id: incident-id }
      (merge incident {
        scene-departure: scene-departure,
        hospital-arrival: hospital-arrival,
        incident-closed: incident-closed
      })
    )
    (ok true)
  )
)

;; Verify community report (by authorized personnel)
(define-public (verify-community-report (report-id uint))
  (let (
    (report (unwrap! (map-get? community-reports { report-id: report-id }) err-not-found))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set community-reports
      { report-id: report-id }
      (merge report { verified: true })
    )
    (ok true)
  )
)


;; title: performance-monitoring-and-accountability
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

