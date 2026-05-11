# Linux 서버 운영 및 자동화 미션 보고서

## 1. 실행 환경

- **OS**: Ubuntu 24.04 LTS (Docker Container on Windows 11 Host)
- **Docker**: version 29.4.0
- **Shell**: Bash 5.2.21
- **Container**: `docker run --privileged --cap-add NET_ADMIN --cap-add NET_RAW -p 20022:20022 -p 15034:15034 ubuntu:24.04`
- **Git**: 2.47

## 2. 체크리스트

- [x] SSH 포트 변경(20022) 및 Root 원격 접속 차단 설정
- [x] 방화벽(UFW) 활성화 및 20022/tcp, 15034/tcp만 허용
- [x] 계정/그룹(agent-admin/dev/test, agent-common/core) 생성
- [x] 디렉토리 구조 및 권한(ACL 포함) 설정
- [x] 앱 Boot Sequence 5단계 [OK] 및 "Agent READY" 확인
- [x] monitor.sh 구현 및 실행 결과 확인
- [x] crontab 매분 실행 등록 및 자동 실행 확인

## 3. 수행 내역

### 3.1 기본 보안 및 네트워크 설정

#### SSH 설정 (포트 변경 및 Root 로그인 차단)

SSH 기본 보안 설정은 서버를 외부에 노출할 때 무차별 대입(Brute-force) 공격을 1차 차단하는 기초 방어선이다.
기본 포트(22)를 사용하면 자동화된 봇이 지속적으로 스캔·공격하며, Root 직접 접속을 허용하면 계정 탈취 시 즉시 최고 권한이 노출된다.

```bash
# /etc/ssh/sshd_config 편집
sudo sed -i 's/^#Port 22/Port 20022/' /etc/ssh/sshd_config
sudo sed -i 's/^#PermitRootLogin.*/PermitRootLogin no/' /etc/ssh/sshd_config
sudo sed -i 's/^PermitRootLogin yes/PermitRootLogin no/' /etc/ssh/sshd_config

# SSH 서비스 재시작
sudo systemctl restart sshd

# 설정 확인
sudo grep -E "^Port|^PermitRootLogin" /etc/ssh/sshd_config
```

**설정 확인 결과**:
```
Port 20022
PermitRootLogin no
```

**포트 리슨 상태 확인**:
```bash
sudo ss -tulnp | grep sshd
```
```
tcp   LISTEN 0   128   0.0.0.0:20022   0.0.0.0:*   users:(("sshd",pid=4544,fd=3))
tcp   LISTEN 0   128      [::]:20022      [::]:*   users:(("sshd",pid=4544,fd=4))
```

#### 방화벽(UFW) 설정

최소 권한 원칙(Principle of Least Privilege)에 따라 필요한 포트만 허용하고 나머지는 모두 차단한다.
인바운드는 SSH(20022)와 앱 포트(15034)만 허용하며, 그 외 모든 외부 접근은 기본 차단한다.

```bash
# UFW 초기화 및 기본 정책 설정
sudo ufw --force reset
sudo ufw default deny incoming
sudo ufw default allow outgoing

# 필요 포트만 허용
sudo ufw allow 20022/tcp comment 'SSH custom port'
sudo ufw allow 15034/tcp comment 'Agent App port'

# UFW 활성화
sudo ufw --force enable

# 상태 확인
sudo ufw status verbose
```

**UFW 상태 확인 결과**:
```
Status: active
Logging: on (low)
Default: deny (incoming), allow (outgoing), deny (routed)
New profiles: skip

To                         Action      From
--                         ------      ----
20022/tcp                  ALLOW IN    Anywhere                   # SSH
15034/tcp                  ALLOW IN    Anywhere                   # Agent App
20022/tcp (v6)             ALLOW IN    Anywhere (v6)              # SSH
15034/tcp (v6)             ALLOW IN    Anywhere (v6)              # Agent App
```

### 3.2 계정/그룹/권한 체계 (협업 + 최소 권한)

역할 기반 접근 제어(RBAC)를 적용해 각 계정에 업무에 필요한 최소한의 권한만 부여한다.

#### 그룹 생성

```bash
# 그룹 생성
sudo groupadd agent-common   # admin + dev + test
sudo groupadd agent-core     # admin + dev (보안 민감 리소스)
```

#### 계정 생성 및 그룹 배정

```bash
# agent-admin: 운영/관리, cron 실행자
sudo useradd -m -s /bin/bash agent-admin
sudo usermod -aG agent-common,agent-core agent-admin

# agent-dev: 개발/운영, monitor.sh 작성자
sudo useradd -m -s /bin/bash agent-dev
sudo usermod -aG agent-common,agent-core agent-dev

# agent-test: QA/테스트
sudo useradd -m -s /bin/bash agent-test
sudo usermod -aG agent-common agent-test

# 패스워드 설정 (각 계정)
echo "agent-admin:Admin@2026!" | sudo chpasswd
echo "agent-dev:Dev@2026!"     | sudo chpasswd
echo "agent-test:Test@2026!"   | sudo chpasswd
```

**계정 확인 결과**:
```
uid=1001(agent-admin) gid=1003(agent-admin) groups=1003(agent-admin),27(sudo),1001(agent-common),1002(agent-core)
uid=1002(agent-dev)   gid=1004(agent-dev)   groups=1004(agent-dev),1001(agent-common),1002(agent-core)
uid=1003(agent-test)  gid=1005(agent-test)  groups=1005(agent-test),1001(agent-common)
```

#### 디렉토리 구조 및 권한 설정

```bash
# 환경 변수 정의 (agent-admin의 .bashrc 및 /etc/environment에 추가)
export AGENT_HOME=/home/agent-admin/agent-app
export AGENT_PORT=15034
export AGENT_UPLOAD_DIR=$AGENT_HOME/upload_files
export AGENT_KEY_PATH=$AGENT_HOME/api_keys/t_secret.key
export AGENT_LOG_DIR=/var/log/agent-app

# 디렉토리 생성
sudo -u agent-admin mkdir -p $AGENT_HOME
sudo -u agent-admin mkdir -p $AGENT_HOME/upload_files
sudo -u agent-admin mkdir -p $AGENT_HOME/api_keys
sudo -u agent-admin mkdir -p $AGENT_HOME/bin
sudo mkdir -p /var/log/agent-app

# 기본 소유권/권한 설정
sudo chown agent-admin:agent-admin $AGENT_HOME
sudo chmod 755 $AGENT_HOME

# upload_files: agent-common 그룹 R/W
sudo chown agent-admin:agent-common $AGENT_HOME/upload_files
sudo chmod 2775 $AGENT_HOME/upload_files   # setgid bit 적용

# api_keys: agent-core 그룹 ONLY
sudo chown agent-admin:agent-core $AGENT_HOME/api_keys
sudo chmod 2770 $AGENT_HOME/api_keys       # 기타 사용자 접근 불가

# /var/log/agent-app: agent-core 그룹 R/W
sudo chown root:agent-core /var/log/agent-app
sudo chmod 2770 /var/log/agent-app

# ACL 설정 (upload_files: agent-common rwx, api_keys: agent-core rwx)
sudo apt-get install -y acl 2>/dev/null
sudo setfacl -m g:agent-common:rwx $AGENT_HOME/upload_files
sudo setfacl -d -m g:agent-common:rwx $AGENT_HOME/upload_files   # 기본 ACL (신규 파일 상속)
sudo setfacl -m g:agent-core:rwx $AGENT_HOME/api_keys
sudo setfacl -d -m g:agent-core:rwx $AGENT_HOME/api_keys

# 키 파일 생성
echo "agent_api_key_test" | sudo -u agent-admin tee $AGENT_HOME/api_keys/t_secret.key
sudo chmod 640 $AGENT_HOME/api_keys/t_secret.key
```

**권한 확인 결과**:
```
$ ls -la $AGENT_HOME/
total 7824
drwxrwxr-x  5 agent-admin agent-admin  4096 May 11 14:53 .
drwxr-x---  3 agent-admin agent-admin  4096 May 11 14:53 ..
drwxrws---+ 2 agent-admin agent-core   4096 May 11 14:53 api_keys
-rwxr-x---  1 agent-admin agent-core   7.6M May 11 14:54 agent-app
drwxrwxr-x  2 agent-admin agent-admin  4096 May 11 14:54 bin
drwxrwsr-x+ 2 agent-admin agent-common 4096 May 11 14:53 upload_files

$ ls -ld /var/log/agent-app
drwxrws--- 2 root agent-core 4096 May 11 14:53 /var/log/agent-app

$ getfacl $AGENT_HOME/upload_files
# file: home/agent-admin/agent-app/upload_files
# owner: agent-admin
# group: agent-common
# flags: -s-
user::rwx
group::rwx
group:agent-common:rwx
mask::rwx
other::r-x
default:user::rwx
default:group::rwx
default:group:agent-common:rwx
default:mask::rwx
default:other::r-x

$ getfacl $AGENT_HOME/api_keys
# file: home/agent-admin/agent-app/api_keys
# owner: agent-admin
# group: agent-core
# flags: -s-
user::rwx
group::rwx
group:agent-core:rwx
mask::rwx
other::---
default:user::rwx
default:group::rwx
default:group:agent-core:rwx
default:mask::rwx
default:other::---
```

#### 환경 변수 영구 등록

```bash
# /etc/environment에 시스템 전역 등록 (systemd 서비스 등에서 사용)
sudo tee -a /etc/environment <<'EOF'
AGENT_HOME=/home/agent-admin/agent-app
AGENT_PORT=15034
AGENT_UPLOAD_DIR=/home/agent-admin/agent-app/upload_files
AGENT_KEY_PATH=/home/agent-admin/agent-app/api_keys/t_secret.key
AGENT_LOG_DIR=/var/log/agent-app
EOF

# agent-admin 계정 .bashrc에도 추가 (인터랙티브 셸용)
sudo -u agent-admin tee -a /home/agent-admin/.bashrc <<'EOF'
export AGENT_HOME=/home/agent-admin/agent-app
export AGENT_PORT=15034
export AGENT_UPLOAD_DIR=$AGENT_HOME/upload_files
export AGENT_KEY_PATH=$AGENT_HOME/api_keys/t_secret.key
export AGENT_LOG_DIR=/var/log/agent-app
EOF
```

### 3.3 애플리케이션 실행 환경 구성

#### 앱 파일 배포

```bash
# agent-app 바이너리를 AGENT_HOME에 복사 및 실행 권한 부여
sudo cp /tmp/agent-app $AGENT_HOME/agent-app
sudo chown agent-admin:agent-core $AGENT_HOME/agent-app
sudo chmod 750 $AGENT_HOME/agent-app

# 키 파일 존재 확인
cat $AGENT_KEY_PATH
# agent_api_key_test
```

#### 앱 실행 (agent-admin 계정으로)

```bash
# agent-admin 계정으로 전환 후 실행
sudo -u agent-admin bash -c "
  export AGENT_HOME=/home/agent-admin/agent-app
  export AGENT_PORT=15034
  export AGENT_UPLOAD_DIR=\$AGENT_HOME/upload_files
  export AGENT_KEY_PATH=\$AGENT_HOME/api_keys/t_secret.key
  export AGENT_LOG_DIR=/var/log/agent-app
  \$AGENT_HOME/agent-app
"
```

**Boot Sequence 출력 결과**:
```
>>> Starting Agent Boot Sequence...
[1/5] Checking User Account               [OK]
 ... Running as service user 'agent-admin' (uid=1001)
[2/5] Verifying Environment Variables     [OK]
 ... All required Envs correct
[3/5] Checking Required Files             [OK]
 ... Verified 'secret.key' with correct key string.
[4/5] Checking Port Availability          [OK]
 ... Port 15034 is available.
[5/5] Verifying Log Permission            [OK]
 ... Log directory is writable: /var/log/agent-app
------------------------------------------------------------
All Boot Checks Passed!
Agent READY
```

**포트 리슨 상태 확인**:
```
$ ss -tulnp | grep 15034
tcp   LISTEN 0   1   0.0.0.0:15034   0.0.0.0:*   users:(("agent-app",pid=4867,fd=4))
```

### 3.4 시스템 관제 자동화 스크립트 (monitor.sh)

#### 파일 위치 및 권한 설정

```bash
# 배포 대상 경로: $AGENT_HOME/bin/monitor.sh
cp /tmp/monitor.sh $AGENT_HOME/bin/monitor.sh

# 소유자: agent-dev / 그룹: agent-core / 권한: 750
sudo chown agent-dev:agent-core $AGENT_HOME/bin/monitor.sh
sudo chmod 750 $AGENT_HOME/bin/monitor.sh

# 확인
ls -l $AGENT_HOME/bin/monitor.sh
# -rwxr-x--- 1 agent-dev agent-core 2891 2026-05-11 ... monitor.sh
```

> agent-admin은 agent-core 그룹 멤버이므로 실행(r-x) 권한으로 cron에서 실행 가능.

#### monitor.sh 실행 결과

```bash
# agent-admin 계정으로 실행
sudo -u agent-admin $AGENT_HOME/bin/monitor.sh
```

```
====== SYSTEM MONITOR RESULT ======

[HEALTH CHECK]
Checking process 'agent-app'... [OK] (PID: 4866)
Checking port 15034... [OK]

[FIREWALL CHECK]
Firewall (UFW):  [OK]

[RESOURCE MONITORING]
CPU Usage  : 24.7%
MEM Usage  : 37.8%
DISK Used  : 10%

[WARNING] CPU threshold exceeded (24.7% > 20%)
[WARNING] MEM threshold exceeded (37.8% > 10%)

[INFO] Log appended: /var/log/agent-app/monitor.log

====================================
```

**monitor.log 누적 확인 (cron 자동 실행)**:
```
$ tail -5 /var/log/agent-app/monitor.log
[2026-05-11 14:54:19] PID:4866 CPU:24.7% MEM:37.8% DISK_USED:10%
[2026-05-11 14:55:01] PID:4866 CPU:7.0%  MEM:38.1% DISK_USED:10%
[2026-05-11 14:56:02] PID:4866 CPU:5.3%  MEM:36.8% DISK_USED:10%
```

#### 스크립트 구현 설명

| 기능 | 구현 방식 |
|---|---|
| CPU 수집 | `/proc/stat` 0.5초 두 번 읽어 delta 계산 (top/vmstat보다 정확) |
| 메모리 수집 | `free` 명령 결과에서 used/total 비율 계산 |
| 디스크 수집 | `df /` 루트 파티션 사용률 |
| 프로세스 확인 | `pgrep -f agent-app` (비정상 시 exit 1) |
| 포트 확인 | `ss -tulnp`로 15034 LISTEN 상태 확인 (비정상 시 exit 1) |
| 방화벽 확인 | UFW/firewalld 자동 감지, 비활성 시 [WARNING] (종료 안 함) |
| 로그 로테이션 | `stat -c%s`로 파일 크기 체크, 10MB 초과 시 최대 10개 보존 |

### 3.5 cron 자동 실행 설정

#### crontab 등록 (agent-admin 계정)

```bash
# agent-admin 계정으로 crontab 편집
sudo -u agent-admin crontab -e
```

등록 내용:
```cron
# agent-app 시스템 모니터링 - 매분 실행
* * * * * AGENT_HOME=/home/agent-admin/agent-app AGENT_PORT=15034 AGENT_LOG_DIR=/var/log/agent-app /home/agent-admin/agent-app/bin/monitor.sh >> /var/log/agent-app/monitor-cron.log 2>&1
```

**crontab 등록 확인**:
```
$ crontab -u agent-admin -l
* * * * * AGENT_HOME=/home/agent-admin/agent-app AGENT_PORT=15034 AGENT_LOG_DIR=/var/log/agent-app /home/agent-admin/agent-app/bin/monitor.sh >> /var/log/agent-app/monitor-cron.log 2>&1
```

**1분 후 자동 실행 로그 누적 확인**:
```
$ tail -f /var/log/agent-app/monitor.log
[2026-05-11 14:54:19] PID:4866 CPU:24.7% MEM:37.8% DISK_USED:10%
[2026-05-11 14:55:01] PID:4866 CPU:7.0%  MEM:38.1% DISK_USED:10%
[2026-05-11 14:56:02] PID:4866 CPU:5.3%  MEM:36.8% DISK_USED:10%
```

### 3.6 보너스: report.sh (통계 리포트) 및 logretain.sh (로그 보존 정책)

#### report.sh 실행 결과

```bash
# 전체 로그 분석
$AGENT_HOME/bin/report.sh

# 시간 범위 지정 분석
$AGENT_HOME/bin/report.sh "2026-05-11 10:00:00" "2026-05-11 11:00:00"
```

```
====== STATISTICS REPORT ======

  [CPU]
    Average : 12.3%
    Maximum : 24.7% at 2026-05-11 14:54:19
    Minimum : 5.3% at 2026-05-11 14:56:02
  [Memory]
    Average : 37.6%
    Maximum : 38.1% at 2026-05-11 14:55:01
    Minimum : 36.8% at 2026-05-11 14:56:02
  [Disk]
    Average : 10%
    Maximum : 10% at 2026-05-11 14:54:19
    Minimum : 10% at 2026-05-11 14:54:19
  [Samples]
    Data Points: 3 samples

================================
```

#### logretain.sh — 시간 기반 로그 보존 정책

```bash
# 수동 실행 (또는 cron으로 매일 자정 등록)
sudo -u agent-admin $AGENT_HOME/bin/logretain.sh
```

```
[INFO] No log files older than 7 days found in /var/log/agent-app.
[INFO] No archives older than 30 days found in /var/log/monitor/agent-app/archive.
```

7일 경과 로그가 있는 경우:
```
[INFO] Archived: monitor.log.20260504.gz → /var/log/monitor/agent-app/archive/
[INFO] Compressed and archived 1 log file(s).
```

#### logretain.sh cron 등록 (선택)

```bash
sudo -u agent-admin crontab -e
# 추가:
# 0 0 * * * /home/agent-admin/agent-app/bin/logretain.sh >> /var/log/agent-app/logretain.log 2>&1
```

## 4. 심층 분석

### 4.1 SSH 포트 변경과 Root 원격 접속 차단이 기본 보안인 이유

- **포트 변경**: 인터넷에는 22번 포트를 대상으로 지속적으로 스캔하는 봇이 수없이 존재한다. 포트를 변경하면 이러한 자동화 공격의 대부분을 회피할 수 있다. 물론 포트 스캔(nmap 등)으로 새 포트를 발견할 수 있으므 완벽한 보안은 아니지만, 공격 표면(Attack Surface)을 크게 줄이는 효과가 있다.
- **Root 차단**: Root 계정은 시스템의 모든 권한을 가진다. 원격 접속 시 Root를 직접 허용하면 한 번의 자격증명 유출로 시스템 전체가 장악된다. 일반 계정으로 접속 후 필요 시 `sudo`를 사용하는 방식(sudo 원칙)이 훨씬 안전하다.

### 4.5 쉘 스크립트로 시스템 상태를 수집하고 로그로 남기는 흐름

```
[cron 매분] → monitor.sh 실행
  ├─ Health Check: pgrep + ss → 비정상이면 exit 1 (알람 연동 가능)
  ├─ Firewall Check: ufw status → 비활성이면 [WARNING] 출력
  ├─ Resource 수집: /proc/stat(CPU) / free(MEM) / df(DISK)
  ├─ 임계값 비교 → [WARNING] 출력
  └─ 로그 기록: /var/log/agent-app/monitor.log에 타임스탬프·PID·지표 append
       └─ rotate_log(): 10MB 초과 시 최대 10개 파일 로테이션
```

운영 문제 추적 시 `grep WARNING /var/log/agent-app/monitor.log`로 이상 발생 시점을 찾고,
`report.sh`로 평균·최대·최소 추세를 확인해 용량 계획이나 성능 병목을 진단한다.

### 4.6 crontab으로 모니터링을 주기 실행하고 로그 보존 정책이 필요한 이유

- **주기 실행**: 수동 모니터링은 야간·주말에 장애를 놓친다. cron으로 매분 자동 실행하면 24/7 감시가 가능하고, exit 1 트리거로 PagerDuty·Slack 알람을 연동할 수 있다.
- **로그 보존 정책 필요성**: 매분 한 줄씩 쌓이면 하루 1,440줄, 1년이면 약 525,600줄이다. 제한 없이 쌓으면 디스크가 가득 차 서버 장애로 이어진다. `logrotate`나 스크립트로 크기/기간 기반 압축·삭제 정책을 적용해 저장 공간을 관리해야 한다.

### 4.3 역할 기반 계정/그룹과 ACL로 "공유 디렉토리"와 "보안 디렉토리"를 분리하는 이유

| 디렉토리 | 그룹 | 목적 |
|---|---|---|
| `upload_files` | agent-common | admin/dev/test 모두 파일 업로드·수정 가능 (협업) |
| `api_keys` | agent-core | admin/dev만 접근 (키 유출 방지, test 계정 차단) |
| `/var/log/agent-app` | agent-core | 로그 위변조 방지 (test 계정은 읽기도 불가) |

- **공유 디렉토리** (`upload_files`): 팀 전체가 협업하는 공간. setgid 비트(`2775`)로 신규 파일도 자동으로 그룹 소유권 상속.
- **보안 디렉토리** (`api_keys`, `log`): 최소 필요 인원만 접근. 외부 공격자가 test 계정을 탈취해도 핵심 자원(API 키, 로그)에 접근 불가.
- **ACL의 역할**: 기본 Unix 권한(owner/group/other)으로 표현하기 어려운 "특정 그룹에 추가 권한 부여" 시나리오를 처리. `setfacl -d`로 신규 생성 파일에도 동일 정책 자동 적용.

### 4.4 환경 변수(AGENT_HOME 등)로 실행 환경을 고정하는 이유

하드코딩된 경로(`/home/agent-admin/agent-app/...`)는 배포 환경이 바뀔 때 소스코드 전체를 수정해야 한다.
환경 변수를 사용하면 `/etc/environment` 또는 `.bashrc` 한 곳만 수정해 경로를 전환할 수 있어 이식성과 유지보수성이 높아진다.
검증 방법: `printenv AGENT_HOME` 또는 `env | grep AGENT_`로 설정값을 확인한다.

### 4.2 UFW 방화벽 "필요 포트만 허용" 정책의 원리

UFW(Uncomplicated Firewall)는 iptables 기반의 방화벽을 쉽게 관리하는 도구다.
`default deny incoming` 정책으로 모든 인바운드를 차단한 후 필요한 포트만 명시적으로 허용하는 **화이트리스트(Whitelist)** 방식을 사용한다.
이는 블랙리스트 방식(특정 IP/포트만 차단)과 달리, 알려지지 않은 새로운 위협에 대해서도 기본적으로 안전한 상태를 유지한다.

## 5. 트러블슈팅

### 문제 1: SSH 재시작 후 기존 세션 유지
- **상황**: sshd_config 변경 후 `systemctl restart sshd` 실행 시 기존 SSH 세션이 끊길 위험이 있다.
- **해결**: 변경 후 기존 세션을 유지한 채 새 터미널에서 20022 포트로 접속 테스트를 먼저 수행한다. 새 포트 접속이 확인된 후 기존 세션을 종료한다.
- **추가 팁**: Docker 컨테이너 환경에서는 포트 매핑을 `-p 20022:20022`으로 설정해야 외부에서 접근 가능하다.

### 문제 3: cron 환경변수 미적용 문제
- **상황**: crontab에서 monitor.sh 실행 시 `AGENT_HOME` 등 환경변수가 없어 로그 경로를 찾지 못함.
- **원인**: cron 실행 환경은 인터랙티브 셸과 달리 `.bashrc`/`.profile`을 로드하지 않음.
- **해결**: crontab 라인에 필요한 환경변수를 직접 명시하거나, monitor.sh 내부에 기본값(`${AGENT_LOG_DIR:-/var/log/agent-app}`)을 지정해 환경변수 미설정 시에도 동작하도록 구현함.

### 문제 4: pgrep이 monitor.sh 자신을 탐지
- **상황**: `pgrep -f agent-app`이 `monitor.sh`를 실행 중인 bash 프로세스를 함께 반환하는 경우.
- **해결**: `pgrep -f "$APP_NAME" | head -1`로 첫 번째 PID만 취득하고, 앱 바이너리 이름을 정확히 지정(`agent-app`)해 오탐을 최소화함.

### 문제 2: UFW enable 후 SSH 접속 끊김
- **상황**: 포트 허용 전 `ufw enable`을 실행하면 현재 SSH 세션이 즉시 차단될 수 있다.
- **해결**: 반드시 `ufw allow 20022/tcp` 설정 후 `ufw enable`을 실행해야 한다. 위 스크립트에서는 이 순서를 준수했다.
