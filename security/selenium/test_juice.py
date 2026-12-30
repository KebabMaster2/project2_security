"""Browser-level login / session / storage validation of Juice Shop. Usage: test_juice.py OUTDIR"""
import json, os, secrets, sys, urllib.request
from datetime import datetime, timezone
from selenium import webdriver
from selenium.webdriver.common.by import By
from selenium.webdriver.support.ui import WebDriverWait

OUT = sys.argv[1]
BASE = "http://10.20.10.20:3000"
email, password = f"lab-{secrets.token_hex(4)}@lab.local", secrets.token_urlsafe(16)

def api(path, body):
    req = urllib.request.Request(BASE + path, json.dumps(body).encode(), {"Content-Type": "application/json"})
    return urllib.request.urlopen(req, timeout=20).status

res = {"run_id": os.environ.get("RUN_ID"), "started": datetime.now(timezone.utc).isoformat(), "assertions": {}}
api("/api/Users/", {"email": email, "password": password, "passwordRepeat": password})
opts = webdriver.ChromeOptions()
opts.add_argument("--window-size=1366,900")
d = webdriver.Remote("http://10.20.10.30:4444", options=opts)
try:
    wait = WebDriverWait(d, 30)
    d.get(BASE)
    for name in ("welcomebanner_status", "cookieconsent_status"):
        d.add_cookie({"name": name, "value": "dismiss"})
    d.get(BASE + "/#/login")
    res["assertions"]["anonymous_has_no_token"] = d.execute_script("return localStorage.getItem('token')") is None
    wait.until(lambda x: x.find_element(By.ID, "email")).send_keys(email)
    d.find_element(By.ID, "password").send_keys(password)
    wait.until(lambda x: x.find_element(By.ID, "loginButton").is_enabled())
    d.find_element(By.ID, "loginButton").click()
    wait.until(lambda x: x.execute_script("return localStorage.getItem('token')"))
    token = d.execute_script("return localStorage.getItem('token')")
    who = d.execute_async_script(
        "const done=arguments[0];fetch('/rest/user/whoami',{headers:{Authorization:'Bearer '+localStorage.getItem('token')}})"
        ".then(r=>r.json()).then(done)")
    cookies = d.get_cookies()
    tc = next((c for c in cookies if c["name"] == "token"), None)
    res["assertions"]["token_in_localStorage"] = token.count(".") == 2
    res["assertions"]["token_cookie_present"] = tc is not None
    res["assertions"]["whoami_matches"] = who.get("user", {}).get("email") == email
    # Security observations (expected weaknesses of the training target; informational)
    res["observations"] = {
        "token_cookie_httpOnly": bool(tc and tc.get("httpOnly")), "token_cookie_secure": bool(tc and tc.get("secure")),
        "jwt_readable_by_script": True,
        "localStorage_keys": d.execute_script("return Object.keys(localStorage)"),
        "sessionStorage_keys": d.execute_script("return Object.keys(sessionStorage)"),
        "cookie_names": [c["name"] for c in cookies]}   # values deliberately not stored
    d.save_screenshot(os.path.join(OUT, "selenium-authenticated.png"))
finally:
    d.quit()
res["passed"] = bool(res["assertions"]) and all(res["assertions"].values())
json.dump(res, open(os.path.join(OUT, "selenium.json"), "w"), indent=2)
sys.exit(0 if res["passed"] else 1)
