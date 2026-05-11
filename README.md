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
- [ ] 계정/그룹(agent-admin/dev/test, agent-common/core) 생성
- [ ] 디렉토리 구조 및 권한(ACL 포함) 설정
- [ ] 앱 Boot Sequence 5단계 [OK] 및 "Agent READY" 확인
- [ ] monitor.sh 구현 및 실행 결과 확인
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

## 4. 심층 분석

### 4.1 SSH 포트 변경과 Root 원격 접속 차단이 기본 보안인 이유

- **포트 변경**: 인터넷에는 22번 포트를 대상으로 지속적으로 스캔하는 봇이 수없이 존재한다. 포트를 변경하면 이러한 자동화 공격의 대부분을 회피할 수 있다. 물론 포트 스캔(nmap 등)으로 새 포트를 발견할 수 있으므 완벽한 보안은 아니지만, 공격 표면(Attack Surface)을 크게 줄이는 효과가 있다.
- **Root 차단**: Root 계정은 시스템의 모든 권한을 가진다. 원격 접속 시 Root를 직접 허용하면 한 번의 자격증명 유출로 시스템 전체가 장악된다. 일반 계정으로 접속 후 필요 시 `sudo`를 사용하는 방식(sudo 원칙)이 훨씬 안전하다.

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
