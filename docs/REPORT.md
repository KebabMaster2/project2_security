# Project 2: Telecommunication Security, DevSecOps and Traffic Intelligence

## 1. What this project does

Project 1 was a 5G network that runs in Docker containers. Project 2 adds security to it.

- Scenario A puts a small web application behind the 5G network and protects it.
- Scenario B tests security automatically with Jenkins, a tool that runs a list of steps in order (a "pipeline").

## 2. What was built

### Scenario A

The path of a request is:

phone (UE) → base station (gNB) → 5G user plane function (UPF) → Nginx → Django

- Django is the web application. It is on an internal network, so it cannot be reached directly from the 5G side.
- Nginx stands in front of Django. It handles HTTPS (encrypted web traffic) and sends HTTP users to HTTPS.
- A certificate made for this lab lets the phone check that it is talking to the right server.
- Some pages need a login. Forms are protected against CSRF, an attack where another website sends a request in your name.

### Scenario B

Jenkins runs these tools one after another:

| Tool | What it does |
|---|---|
| ZAP | Scans a web application for security problems |
| Selenium | Controls a web browser to test logging in |
| dumpcap and TShark | Record network traffic and read it |
| Suricata | Looks for attacks in the recorded traffic |
| Trivy | Looks for known weaknesses in software |
| Syft | Makes a list of all software parts (called an SBOM) |
| Python scripts | Connect the results and make the final decision |

The attack target is OWASP Juice Shop, a web shop that is insecure on purpose.

## 3. Results

The tests ran on Ubuntu in a VirtualBox virtual machine. The saved files from the second run are in [`evidence/20261230T161616Z-10/`](evidence/20261230T161616Z-10/).

### 3.1 Scenario A

All 24 checks passed. Every request went through the 5G connection.

- HTTP was redirected to HTTPS.
- Encryption worked with both TLS 1.2 and TLS 1.3.
- Protected pages could not be opened without logging in.
- A form sent without its CSRF token was rejected (error 403).
- The security headers were present.
- The login cookie had the settings Secure, HttpOnly and SameSite=Lax.

The certificate is for `telecom-lab.local` and the address `10.20.6.20`. It was signed by the lab's own certificate authority and is valid until 28 June 2027.

### 3.2 Web application tests

- The environment check before testing passed all 52 points.
- The basic ZAP scan found 101 addresses and 4 types of alert: a missing Content Security Policy header (medium), a cross-domain setting problem (medium), visible timestamps (low) and a note that this is a modern web application (information only).
- The SQL injection test found 1 problem on the login page. SQL injection means typing database commands into an input field. ZAP sent a `'` character in the email field and the server answered with an error. ZAP rates the risk as high but its own confidence as low.
- Selenium could log in. It also showed that the Juice Shop login token can be read by scripts in the page. This is a weakness.

### 3.3 Finding the attack in the network traffic

The recording had 202 web requests. One of them was a test attack that the pipeline sent on purpose.

- Suricata raised 1 alert, for exactly that request.
- It raised no alert for the 14 normal searches sent for comparison.
- The same request was found in the recording and in the Suricata log.

ZAP and Suricata did not detect the same request. ZAP attacked the login page. Suricata detected a product search. The alert also does not prove that an attack succeeded. It only shows that the pattern was in the traffic.

### 3.4 Traffic analysis experiment

Two simple methods tried to find unusual requests.

| Method | Requests marked as unusual (of 202) | Found the test attack? |
|---|---|---|
| Isolation Forest (machine learning) | 0 | No |
| Range check | 185 | Yes |

Neither method worked well. Both learned "normal" from only 14 very similar requests. One method marked nothing, and the other marked almost everything. Much more varied normal traffic is needed.

### 3.5 Software weaknesses

| What was scanned | Critical | High | Parts in SBOM |
|---|---|---|---|
| Project files | 1 | 1 | not made |
| Dockerfiles | 0 | 4 | not made |
| Django image | 1 | 54 | 2773 |
| Nginx image | 1 | 82 | 3467 |
| Juice Shop image | 13 | 84 | 2677 |

- The two problems in the project files are in Django 6.0.8, the version the project guide asks for. Version 6.0.11 fixes both. From reading the code, the application does not seem to use the affected functions, but this was not tested.
- The 4 Dockerfile problems mean that a container runs as the administrator user (root).
- A scanner finding means a weak version is installed. It does not prove that someone can attack it.

## 4. Testing attack detection on a public dataset

### 4.1 The data

The ISCXIDS2012 dataset is recorded network traffic where each connection (a "flow") is marked as normal or attack. All 12 available files from 12 to 17 June were used: 2,071,657 flows and about 76.5 GB of traffic. Of these, 68,910 flows (3.3%) are attacks.

| Day | Type of attack | Flows | Attack flows |
|---|---|---|---|
| 12 June | not known | 133,193 | 2,086 |
| 13 June | break-in from inside the network | 275,528 | 20,358 |
| 14 June | overloading a web server (HTTP DoS) | 171,380 | 3,776 |
| 15 June | many computers attacking together (DDoS) | 571,698 | 37,460 |
| 16 June | normal day | 522,263 | 11 |
| 17 June | guessing SSH passwords (brute force) | 397,595 | 5,219 |

The files only say "normal" or "attack". The type of attack was taken from the day.

### 4.2 The three methods

1. Rules. Simple fixed limits, for example "more than 10 SSH connections from one computer to the same server in one minute". The limits were not changed after seeing the results.
2. Random Forest, mixed test. A machine learning model learns from part of the data and is tested on another part. This was repeated 5 times so that every flow was tested once. Flows from the same 10 minutes were never in both parts.
3. Random Forest, new day. The model learns from all days except one and is tested on that day. This shows what happens with traffic it has not seen.

The model did not use IP addresses, so it could not just remember the attacker. To save memory, it learned from at most 200,000 normal and 100,000 attack flows each time. It was still tested on every flow.

### 4.3 Words used in the tables

- TP: attack correctly found. FN: attack missed.
- FP: normal traffic wrongly marked as attack (false alarm). TN: normal traffic correctly ignored.
- Recall: the share of attacks that were found.
- Precision: the share of alarms that were real attacks.
- F1: one number that combines recall and precision. 1 is best.
- False alarm rate (FPR): the share of normal traffic marked as attack.

### 4.4 Overall results (confusion matrix)

| Method | TP | FP | FN | TN | Precision | Recall | F1 | FPR |
|---|---|---|---|---|---|---|---|---|
| Rules | 45,208 | 240,832 | 23,702 | 1,761,915 | 15.8% | 65.6% | 0.255 | 12.0% |
| Forest, mixed test | 67,009 | 1,869 | 1,901 | 2,000,878 | 97.3% | 97.2% | 0.973 | 0.09% |
| Forest, new day | 27,803 | 2,768 | 41,107 | 1,999,979 | 90.9% | 40.3% | 0.559 | 0.14% |

### 4.5 Attacks found, by day (recall)

| Day and attack | Rules | Forest, mixed test | Forest, new day |
|---|---|---|---|
| 12 June, not known | 46.1% | 100% | 100% |
| 13 June, break-in | 80.7% | 94.7% | 94.0% |
| 14 June, HTTP DoS | 56.6% | 88.0% | 43.4% |
| 15 June, DDoS | 54.8% | 99.0% | 0.4% |
| 16 June, 11 attack flows | 0 of 11 | 11 of 11 | 11 of 11 |
| 17 June, SSH guessing | 98.9% | 99.9% | 91.5% |

The results for each single file are in [`../ids-eval/results/report.md`](../ids-eval/results/report.md).

### 4.6 What the results mean

- The mixed test looks very good, but it is probably too hopeful. The model learned from the same attacks it was later tested on, only at other times.
- The new day test is closer to real life. It found less than half of the attack flows. It almost completely missed the DDoS attack (149 of 37,460).
- The rules made too many false alarms. About 5 of every 6 alarms were wrong. They worked well only for finding SSH password guessing.
- The forest marked very little normal traffic as attack. The rules marked 12% of it.

Accuracy alone does not say much here. A method that always says "normal" is right 96.7% of the time, but finds no attacks. The rules were right only 87.2% of the time. This is why the tables show recall, precision and false alarms.

### 4.7 Limits of this test

- The data is from 2010. Networks and attacks have changed, and much more traffic is encrypted now.
- The traffic was made in a test lab.
- Attack flows are rare, and most are on a few days.
- The dataset's web page calls 12 June normal, but the file contains attack labels.
- The methods use totals for a whole connection, so they can only decide after it ends.
- This is not a test of a real 5G network. The data has no 5G signalling or tunnels between network parts. A real operator would need to monitor several points in the network and keep checking the model with new traffic.

## 5. Final decision step (Security Gate)

The gate reads the results and answers PASS or REJECT. It has two modes.

| What is checked | REPORT_ONLY | ENFORCE |
|---|---|---|
| Did all tests run, and were the planned test attacks found? | must pass | must pass |
| Critical or high software weaknesses (limit is 0) | written down only | build is rejected |
| Other alerts and the traffic analysis | written down only | written down only |

| Run | Mode | Result |
|---|---|---|
| Build 8 | REPORT_ONLY | PASS |
| Build 10 | ENFORCE | REJECT |

Both runs found 16 critical and 225 high weaknesses. Only the mode was different. A PASS means the testing worked. It does not mean the application is safe.

## 6. LLM cross-check

Gemini 3 Flash was asked to check two things on 31 December 2026. It got only the question files, not the expected answers. Its answers were then checked against the original files. It had no part in finding problems or in the gate decision.

| Task | What Gemini said | What the files show |
|---|---|---|
| Are the Django and Juice Shop findings in the SBOM? | all 80 shown findings match | the same |
| Did ZAP and Suricata confirm the same successful attack? | this cannot be proven from the data given | they are two different requests, and success is not shown |

There was one disagreement. Gemini said Suricata may have matched traffic made by ZAP, because the evidence it got could not rule this out. The recording shows the request was made by `curl`, the pipeline's own test step, before the targeted ZAP scan started.

Full records are in [`llm-crosscheck.md`](llm-crosscheck.md).

## 7. Changes from the project guide

| Change | Why |
|---|---|
| The basic ZAP scan uses a plan file instead of the `zap-baseline.py` script | It does the same kind of scan and makes the same report types |
| Fixed version of ZAP (2.17.0) instead of `stable` | So that every run uses the same version |
| Suricata uses only the lab's own rule and skips checksum checks | The test is predictable, and recorded checksums can be wrong |
| Suricata runs as the root user | Otherwise it could not read one of its own files |
| The recording is saved to a temporary folder and then copied | The recording tool was not allowed to write to the final folder |
| TShark and jq are installed inside Jenkins | So the pipeline can use them |
| TLS was tested with curl next to the phone, without extra test containers | It makes the same checks |
| cAdvisor and the `obs-net` network were added | The guide lists them, but Project 1 did not have them |
| A second traffic analysis method was added | The first one could not use values that never changed |

`nginx:latest` is used as the guide asks. This means the version can change over time.

## 8. Known problems

- The simulated radio connection sometimes drops. The gNB and UE containers then need a restart. The cause was not found. One Jenkins run failed because of this.
- Jenkins can control Docker, which gives it full control of the computer. This is only acceptable in a lab.
- The Suricata rule finds only one exact text pattern. An attacker could easily avoid it.
- ZAP 2.17.0 warns that it is more than a year old.
- Trivy had a security incident in March 2026 with versions 0.69.4 to 0.69.6. This project uses 0.75.0.
- Scan numbers can change on another day, because the list of known weaknesses is updated often.
