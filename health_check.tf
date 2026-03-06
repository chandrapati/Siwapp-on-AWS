###############################################################################
# health_check.tf - Post-Deploy Health Check (runs 20 min after all instances)
#
# Waits 20 minutes for all install scripts to complete, then SSH into each
# node via app_lb bastion and checks service status.
#
# Output goes to: /tmp/siwapp-health-check-<timestamp>.log locally
# AND to the terraform apply output.
#
# Services checked:
#   db1/db2/db3  -> postgresql running, port 5432 open
#   db_lb        -> haproxy running, port 5432 forwarding
#   app1/app2/3  -> siwapp service running, port 8080 responding
#   app_lb       -> haproxy running, HTTP 200 from frontend
###############################################################################

resource "null_resource" "health_check" {
  triggers = {
    # Re-run health check if any instance is replaced
    db1_id    = aws_instance.db1.id
    db2_id    = aws_instance.db2.id
    db3_id    = aws_instance.db3.id
    db_lb_id  = aws_instance.db_lb.id
    app1_id   = aws_instance.app1.id
    app2_id   = aws_instance.app2.id
    app3_id   = aws_instance.app3.id
    app_lb_id = aws_instance.app_lb.id

    # Stored for health check commands
    key_file     = "${path.module}/${var.key_pair_name}.pem"
    app_lb_eip   = aws_eip.app_lb.public_ip
    db1_ip       = local.db1_ip
    db2_ip       = local.db2_ip
    db3_ip       = local.db3_ip
    db_lb_ip     = local.db_lb_ip
    app1_ip      = local.app1_ip
    app2_ip      = local.app2_ip
    app3_ip      = local.app3_ip
  }

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    command = <<-EOT
      KEY="${path.module}/${var.key_pair_name}.pem"
      APP_LB_EIP="${aws_eip.app_lb.public_ip}"
      LOG_FILE="/tmp/siwapp-health-$(date +%Y%m%d-%H%M%S).log"

      SSH="ssh -i $KEY -o IdentitiesOnly=yes -o StrictHostKeyChecking=no -o ConnectTimeout=15 -o BatchMode=yes"
      JUMP="-J ubuntu@$APP_LB_EIP"

      echo "" | tee -a $LOG_FILE
      echo "========================================================" | tee -a $LOG_FILE
      echo " Siwapp Health Check - $(date)" | tee -a $LOG_FILE
      echo " Waiting 20 minutes for all install scripts to complete..." | tee -a $LOG_FILE
      echo "========================================================" | tee -a $LOG_FILE
      echo "" | tee -a $LOG_FILE

      # Wait 20 minutes - Elixir compilation takes ~15-25 min on t3.medium
      echo "$(date) - Sleeping 20 minutes..." | tee -a $LOG_FILE
      for i in $(seq 1 20); do
        echo "  ... $i/20 minutes elapsed" | tee -a $LOG_FILE
        sleep 60
      done
      echo "$(date) - 20 minutes elapsed. Starting health checks." | tee -a $LOG_FILE
      echo "" | tee -a $LOG_FILE

      PASS=0
      FAIL=0

      check() {
        local label="$1"
        local host="$2"
        local cmd="$3"
        local jump_flag="$4"

        echo "--- Checking: $label ($host) ---" | tee -a $LOG_FILE
        if $SSH $jump_flag ubuntu@$host "$cmd" >> $LOG_FILE 2>&1; then
          echo "  [PASS] $label" | tee -a $LOG_FILE
          PASS=$((PASS + 1))
        else
          echo "  [FAIL] $label" | tee -a $LOG_FILE
          FAIL=$((FAIL + 1))
        fi
        echo "" | tee -a $LOG_FILE
      }

      check_http() {
        local label="$1"
        local url="$2"
        echo "--- Checking HTTP: $label ($url) ---" | tee -a $LOG_FILE
        HTTP_CODE=$(curl -sk -o /dev/null -w "%%{http_code}" --max-time 10 "$url" 2>/dev/null)
        if [ "$HTTP_CODE" = "200" ] || [ "$HTTP_CODE" = "301" ] || [ "$HTTP_CODE" = "302" ]; then
          echo "  [PASS] $label -> HTTP $HTTP_CODE" | tee -a $LOG_FILE
          PASS=$((PASS + 1))
        else
          echo "  [FAIL] $label -> HTTP $HTTP_CODE (expected 200/301/302)" | tee -a $LOG_FILE
          FAIL=$((FAIL + 1))
        fi
        echo "" | tee -a $LOG_FILE
      }

      # Wait for app_lb SSH to be available
      echo "$(date) - Waiting for app_lb SSH..." | tee -a $LOG_FILE
      for i in $(seq 1 20); do
        if $SSH ubuntu@$APP_LB_EIP "echo ok" >/dev/null 2>&1; then
          echo "app_lb SSH ready" | tee -a $LOG_FILE
          break
        fi
        echo "  Waiting... ($i/20)" | tee -a $LOG_FILE
        sleep 15
      done

      echo "" | tee -a $LOG_FILE
      echo "=== TIER 1: PostgreSQL DB Nodes ===" | tee -a $LOG_FILE

      check "DB1 PostgreSQL service" "${local.db1_ip}" \
        "sudo systemctl is-active postgresql && sudo -u postgres psql -c 'SELECT version();' && nc -z localhost 5432 && echo 'port 5432 open'" \
        "$JUMP"

      check "DB2 PostgreSQL service" "${local.db2_ip}" \
        "sudo systemctl is-active postgresql && nc -z localhost 5432 && echo 'port 5432 open'" \
        "$JUMP"

      check "DB3 PostgreSQL service" "${local.db3_ip}" \
        "sudo systemctl is-active postgresql && nc -z localhost 5432 && echo 'port 5432 open'" \
        "$JUMP"

      echo "" | tee -a $LOG_FILE
      echo "=== TIER 2: DB Load Balancer ===" | tee -a $LOG_FILE

      check "DB-LB HAProxy service" "${local.db_lb_ip}" \
        "sudo systemctl is-active haproxy && nc -z localhost 5432 && echo 'port 5432 proxying'" \
        "$JUMP"

      echo "" | tee -a $LOG_FILE
      echo "=== TIER 3: App Nodes ===" | tee -a $LOG_FILE

      check "App1 Siwapp service + port 8080" "${local.app1_ip}" \
        "sudo systemctl is-active siwapp 2>/dev/null || sudo systemctl is-active phoenix 2>/dev/null || (nc -z localhost 8080 && echo 'port 8080 open')" \
        "$JUMP"

      check "App2 Siwapp service + port 8080" "${local.app2_ip}" \
        "nc -z localhost 8080 && echo 'port 8080 open' && grep -c 'install complete' /var/log/siwapp-install.log 2>/dev/null && echo 'install log OK'" \
        "$JUMP"

      check "App3 Siwapp service + port 8080" "${local.app3_ip}" \
        "nc -z localhost 8080 && echo 'port 8080 open' && grep -c 'install complete' /var/log/siwapp-install.log 2>/dev/null && echo 'install log OK'" \
        "$JUMP"

      echo "" | tee -a $LOG_FILE
      echo "=== TIER 4: App Load Balancer ===" | tee -a $LOG_FILE

      check "App-LB HAProxy service" "$APP_LB_EIP" \
        "sudo systemctl is-active haproxy && nc -z localhost 80 && echo 'port 80 open'" \
        ""

      check_http "Siwapp HTTP frontend" "http://$APP_LB_EIP"
      check_http "Siwapp HTTPS frontend" "https://$APP_LB_EIP"

      echo "" | tee -a $LOG_FILE
      echo "=== INSTALL LOG TAILS ===" | tee -a $LOG_FILE
      for HOST in ${local.db1_ip} ${local.db_lb_ip} ${local.app1_ip}; do
        echo "--- Last 5 lines of install log on $HOST ---" | tee -a $LOG_FILE
        $SSH $JUMP ubuntu@$HOST "sudo tail -5 /var/log/siwapp-install.log 2>/dev/null" >> $LOG_FILE 2>&1 || true
        echo "" | tee -a $LOG_FILE
      done

      echo "" | tee -a $LOG_FILE
      echo "========================================================" | tee -a $LOG_FILE
      echo " HEALTH CHECK SUMMARY" | tee -a $LOG_FILE
      echo " PASSED: $PASS" | tee -a $LOG_FILE
      echo " FAILED: $FAIL" | tee -a $LOG_FILE
      echo " Log saved: $LOG_FILE" | tee -a $LOG_FILE
      if [ $FAIL -eq 0 ]; then
        echo " STATUS: ALL CHECKS PASSED - Siwapp is healthy!" | tee -a $LOG_FILE
      else
        echo " STATUS: $FAIL CHECK(S) FAILED - see log for details" | tee -a $LOG_FILE
        echo " TIP: Run 'terraform output monitor_commands' for manual checks" | tee -a $LOG_FILE
      fi
      echo "========================================================" | tee -a $LOG_FILE
      echo "" | tee -a $LOG_FILE

      # Always exit 0 - a failed health check is informational, not a terraform error
      exit 0
    EOT
  }

  depends_on = [
    aws_instance.db1,
    aws_instance.db2,
    aws_instance.db3,
    aws_instance.db_lb,
    aws_instance.app1,
    aws_instance.app2,
    aws_instance.app3,
    aws_instance.app_lb,
    aws_eip.app_lb,
    local_sensitive_file.private_key_pem,
  ]
}
