region = "ap-south-1"

cities = {
  mumbai    = { latitude = 19.076, longitude = 72.8777 }
  delhi     = { latitude = 28.6139, longitude = 77.209 }
  bengaluru = { latitude = 12.9716, longitude = 77.5946 }
}

# Add your address to get alerts (AWS sends a confirmation e-mail first).
alert_emails = []

monthly_budget_usd = 10

# Dev runs on demand; flip to true to try the daily schedules.
schedules_enabled = false
