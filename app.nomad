job "consul-monitor" {
  datacenters = ["homelab"]
  type        = "service"

  group "monitor" {
    count = 1

    network {
      mode = "host"
    }

    restart {
      attempts = 2
      interval = "30m"
      delay    = "15s"
      mode     = "fail"
    }

    task "python-monitor" {
      driver = "docker"

      config {
        image   = "python:3.11-slim"
        command = "/bin/bash"
        args = [
          "-c",
          "pip install requests && python -u /local/monitor.py"
        ]
      }

      env {
        NODE_IP = "${attr.unique.network.ip-address}"
      }

      resources {
        cpu    = 100
        memory = 512
      }

      template {
        destination = "local/monitor.py"
        data        = <<EOH
import requests
import threading
import time
import sys
import os

NODE_IP = os.environ.get('NODE_IP', '10.1.1.56')
CONSUL_HTTP_ADDR = f"http://{NODE_IP}:8501"

# Services to monitor
SERVICES = [
    "planka",
    "cloudflared",
    "jellyfin",
    "traefik",
    "consul"
]

def check_service(service_name):
    try:
        url = f"{CONSUL_HTTP_ADDR}/v1/health/service/{service_name}"
        response = requests.get(url, timeout=5)
        if response.status_code == 200:
            data = response.json()
            if data:
                # Check if any instance is healthy
                for instance in data:
                    checks = instance.get('Checks', [])
                    healthy = all(c['Status'] == 'passing' for c in checks)
                    if healthy:
                        return True, "healthy"
                return False, "unhealthy"
            return False, "no instances"
        return False, f"http {response.status_code}"
    except Exception as e:
        return False, str(e)

def send_alert(message, emoji="warning", channel="default"):
    print(f"[{emoji}] {message}")
    sys.stdout.flush()

def main():
    print("Consul Monitor starting...")
    sys.stdout.flush()
    
    # Track state
    last_status = {s: 'unknown' for s in SERVICES}
    last_healthy_time = {s: time.time() for s in SERVICES}
    
    while True:
        for service in SERVICES:
            try:
                is_healthy, status_msg = check_service(service)
                current_status = 'passing' if is_healthy else 'critical'
                
                if last_status[service] != 'unknown' and current_status != last_status[service]:
                    if current_status == 'critical':
                        send_alert(f"Service {service} is DOWN: {status_msg}", "x")
                    else:
                        downtime = time.time() - last_healthy_time[service]
                        send_alert(f"Service {service} recovered (was down for {downtime:.0f}s)", "white_check_mark")
                
                if is_healthy:
                    last_healthy_time[service] = time.time()
                
                last_status[service] = current_status
                
            except Exception as e:
                print(f"Error checking {service}: {e}")
                sys.stdout.flush()
        
        time.sleep(10)

if __name__ == "__main__":
    main()
EOH
      }
    }
  }
}
