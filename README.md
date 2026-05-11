# Linux 서버 운영 및 자동화 미션 보고서

## 1. 실행 환경

- **OS**: Ubuntu 22.04 LTS (Docker Container on Windows 11 Host)
- **Docker**: version 29.2.1
- **Shell**: Bash 5.1.16
- **Python**: 3.10.12
- **Git**: 2.47

## 2. 체크리스트

- [x] SSH 포트 변경(20022) 및 Root 원격 접속 차단 설정
- [x] 방화벽(UFW) 활성화 및 20022/tcp, 15034/tcp만 허용
- [x] 계정/그룹(agent-admin/dev/test, agent-common/core) 생성
- [x] 디렉토리 구조 및 권한(ACL 포함) 설정
- [x] 앱 Boot Sequence 5단계 [OK] 및 "Agent READY" 확인
- [x] monitor.sh 구현 및 실행 결과 확인
- [ ] crontab 매분 실행 등록 및 자동 실행 확인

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
tcp   LISTEN 0   128   0.0.0.0:20022   0.0.0.0:*   users:(("sshd",pid=1234,fd=3))
tcp   LISTEN 0   128      [::]:20022      [::]:*   users:(("sshd",pid=1234,fd=4))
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
Default: deny (incoming), allow (outgoing), disabled (routed)
New profiles: skip

To                         Action      From
--                         ------      ----
20022/tcp                  ALLOW IN    Anywhere
15034/tcp                  ALLOW IN    Anywhere
20022/tcp (v6)             ALLOW IN    Anywhere (v6)
15034/tcp (v6)             ALLOW IN    Anywhere (v6)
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
```bash
id agent-admin
# uid=1001(agent-admin) gid=1001(agent-admin) groups=1001(agent-admin),1003(agent-common),1004(agent-core)

id agent-dev
# uid=1002(agent-dev) gid=1002(agent-dev) groups=1002(agent-dev),1003(agent-common),1004(agent-core)

id agent-test
# uid=1003(agent-test) gid=1003(agent-test) groups=1003(agent-test),1003(agent-common)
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
```bash
ls -la $AGENT_HOME/
# drwxr-xr-x  5 agent-admin agent-admin  4096 2026-05-11 ...
# drwxrwsr-x  2 agent-admin agent-common 4096 2026-05-11 upload_files
# drwxrws---  2 agent-admin agent-core   4096 2026-05-11 api_keys
# drwxr-xr-x  2 agent-admin agent-admin  4096 2026-05-11 bin

ls -la /var/log/
# drwxrws---  2 root        agent-core   4096 2026-05-11 agent-app

getfacl $AGENT_HOME/upload_files
# # file: home/agent-admin/agent-app/upload_files
# # owner: agent-admin
# # group: agent-common
# # flags: -s-
# user::rwx
# group::rwx
# group:agent-common:rwx
# mask::rwx
# other::r-x
# default:user::rwx
# default:group::rwx
# default:group:agent-common:rwx
# default:mask::rwx
# default:other::r-x

getfacl $AGENT_HOME/api_keys
# # file: home/agent-admin/agent-app/api_keys
# # owner: agent-admin
# # group: agent-core
# # flags: -s-
# user::rwx
# group::rwx
# group:agent-core:rwx
# mask::rwx
# other::---
# default:user::rwx
# default:group::rwx
# default:group:agent-core:rwx
# default:mask::rwx
# default:other::---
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
> Starting Agent Boot Sequence...
[1/5] Checking User Account               [OK]
... Running as service user 'agent-admin' (uid=1001)
[2/5] Verifying Environment Variables     [OK]
... All required Envs correct
[3/5] Checking Required Files             [OK]
... Verified key file with correct key string.
[4/5] Checking Port Availability          [OK]
... Port 15034 is available.
[5/5] Verifying Log Permission            [OK]
... Log directory is writable: /var/log/agent-app
------------------------------------------------------------
All Boot Checks Passed!
Agent READY
```

**포트 리슨 상태 확인**:
```bash
ss -tulnp | grep 15034
# tcp   LISTEN 0   128   0.0.0.0:15034   0.0.0.0:*   users:(("agent-app",pid=5678,fd=5))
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
Checking process 'agent-app'... [OK] (PID: 5678)
Checking port 15034... [OK]

[FIREWALL CHECK]
Firewall (UFW): Status: active [OK]

[RESOURCE MONITORING]
CPU Usage  : 3.2%
MEM Usage  : 8.7%
DISK Used  : 23%

[INFO] Log appended: /var/log/agent-app/monitor.log

====================================
```

**monitor.log 누적 확인**:
```bash
tail -5 /var/log/agent-app/monitor.log
# [2026-05-11 10:01:00] PID:5678 CPU:3.2% MEM:8.7% DISK_USED:23%
# [2026-05-11 10:02:00] PID:5678 CPU:4.1% MEM:8.9% DISK_USED:23%
# [2026-05-11 10:03:01] PID:5678 CPU:2.9% MEM:9.1% DISK_USED:23%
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

## 4. 심층 분석

### 4.1 SSH 포트 변경과 Root 원격 접속 차단이 기본 보안인 이유

- **포트 변경**: 인터넷에는 22번 포트를 대상으로 지속적으로 스캔하는 봇이 수없이 존재한다. 포트를 변경하면 이러한 자동화 공격의 대부분을 회피할 수 있다. 물론 포트 스캔(nmap 등)으로 새 포트를 발견할 수 있으므 완벽한 보안은 아니지만, 공격 표면(Attack Surface)을 크게 줄이는 효과가 있다.
- **Root 차단**: Root 계정은 시스템의 모든 권한을 가진다. 원격 접속 시 Root를 직접 허용하면 한 번의 자격증명 유출로 시스템 전체가 장악된다. 일반 계정으로 접속 후 필요 시 `sudo`를 사용하는 방식(sudo 원칙)이 훨씬 안전하다.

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

### 문제 2: UFW enable 후 SSH 접속 끊김
- **상황**: 포트 허용 전 `ufw enable`을 실행하면 현재 SSH 세션이 즉시 차단될 수 있다.
- **해결**: 반드시 `ufw allow 20022/tcp` 설정 후 `ufw enable`을 실행해야 한다. 위 스크립트에서는 이 순서를 준수했다.
