# #74 MQTT device security

Base: b12a2a0 / PR #90 (unmerged). One branch/PR; no deploy, no firmware or Flutter changes.

1. Add pure transport/profile policy tests: TLS requires explicit CA/hostname verification; plaintext only explicit loopback QA; all 13 event types keep their meanings.
2. Implement Mosquitto Dynamic Security RPC with a separate TLS admin identity and bounded synchronous requests outside callbacks. Exact per-device event ACL, exact future receipt subscribe, deny all other traffic. Test against installed Mosquitto 2.1.2 before selecting it.
3. Add migration 010 and internal C++ DeviceSecurityService for #75: random 256-bit credentials, encrypted recovery copy bound to home/device, durable pending/ready/revoked states. No public provisioning endpoint or BLE/QR implementation. DB row locks serialize provisioning/retire; retry after partial broker/DB failure; revoke disables active session and never re-enables retired identities. Existing main loop reconciles pending operations.
4. Ingest event/heartbeat and alarm mutation in a single DB transaction under the device lock; check profile, lifecycle, ready credential, revocation. Keep legacy only explicit QA, remove raw payload/error logging. Preserve current parser and 1–30s Paho reconnect.
5. Isolated real TLS broker/PostgreSQL/backend tests: two homes, exact ACL, identity/subscribe/wildcard/anonymous/password negatives; bad CA/hostname/expired certificate; revoke active/reconnect; partial failures/retry/concurrency; history/race. Run existing CTest/alarm/API/PostgreSQL/MQTT regressions. Inventory before/after and ownership-checked cleanup only own containers.
6. Review diff, document PowerShell 7 acceptance, commit/push and Draft PR Refs #74 dependent on #90; verify CI. Hardware NOT RUN.

Review focus: lost RPC ACK after broker success; retire racing with enable; event/clear racing with retirement; persisted MQTT sessions; profile mismatch or legacy accepted outside explicit QA. Each must have automated evidence. No production credentials or keys, all QA keys transient.
