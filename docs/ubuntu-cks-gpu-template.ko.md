# Mold Kubernetes용 Ubuntu GPU VM 템플릿 설계

[Epic #1](https://github.com/ablecloud-team/ablestack-kubernetes-template/issues/1)

## 현재 Mold 동작

| 경로 | 소스에서 확인한 동작 | 이미지 요구사항 |
| --- | --- | --- |
| 템플릿 선택 | CKS는 기본으로 Zone의 Ready 상태 시스템 VM 템플릿을 조회한다. `nodetemplates`로 control, worker, etcd의 템플릿을 개별 지정할 수 있다. 생성 시 기본 템플릿도 조회하므로 커스텀 이미지를 등록한 Zone에서도 기존 시스템 VM 템플릿이 필요하다. | Ubuntu를 일반 사용자 VM 템플릿으로 등록하고 CKS 역할별로 선택한다. [템플릿 해석](https://github.com/ablecloud-team/ablestack-cloud/blob/405093db40a88eec2ad3924897aed9b3f4b8f711/plugins/integrations/kubernetes-service/src/main/java/com/cloud/kubernetes/cluster/KubernetesClusterManagerImpl.java#L595-L633) · [클러스터 생성](https://github.com/ablecloud-team/ablestack-cloud/blob/405093db40a88eec2ad3924897aed9b3f4b8f711/plugins/integrations/kubernetes-service/src/main/java/com/cloud/kubernetes/cluster/KubernetesClusterManagerImpl.java#L2018-L2030) |
| 등록과 선택 | 등록의 `forcks` 속성을 저장한다. UI는 `forcks=true`와 `isready=true`인 목록을 조회하고 역할별 UUID를 전송한다. | KVM, QCOW2, amd64와 맞는 Ubuntu Guest OS 유형으로 등록하고, 대상 계정에 공개 범위를 설정한다. [등록 API](https://github.com/ablecloud-team/ablestack-cloud/blob/405093db40a88eec2ad3924897aed9b3f4b8f711/api/src/main/java/org/apache/cloudstack/api/command/user/template/RegisterTemplateCmd.java#L172-L185) · [CKS 템플릿 조회 UI](https://github.com/ablecloud-team/ablestack-cloud/blob/405093db40a88eec2ad3924897aed9b3f4b8f711/ui/src/views/compute/CreateKubernetesCluster.vue#L944-L966) · [역할별 선택 UI](https://github.com/ablecloud-team/ablestack-cloud/blob/405093db40a88eec2ad3924897aed9b3f4b8f711/ui/src/views/compute/CreateKubernetesCluster.vue#L1139-L1174) |
| VM 자원 | worker 생성 시 역할별 컴퓨트 오퍼링과 worker 템플릿을 일반 사용자 VM 생성 경로에 전달한다. Mold에 물리 GPU `passthrough` 프로파일과 GPU 수량을 오퍼링에 지정하는 모델이 있다. | 고정 CPU·메모리의 GPU 오퍼링을 worker에만 지정한다. [worker 생성](https://github.com/ablecloud-team/ablestack-cloud/blob/405093db40a88eec2ad3924897aed9b3f4b8f711/plugins/integrations/kubernetes-service/src/main/java/com/cloud/kubernetes/cluster/actionworkers/KubernetesClusterResourceModifierActionWorker.java#L439-L485) · [GPU 오퍼링 API](https://github.com/ablecloud-team/ablestack-cloud/blob/405093db40a88eec2ad3924897aed9b3f4b8f711/api/src/main/java/org/apache/cloudstack/api/command/admin/offering/CreateServiceOfferingCmd.java#L280-L297) · [패스스루 프로파일](https://github.com/ablecloud-team/ablestack-cloud/blob/405093db40a88eec2ad3924897aed9b3f4b8f711/server/src/main/java/org/apache/cloudstack/gpu/GpuServiceImpl.java#L574-L577) |
| 노드 부트스트랩 | CKS가 cloud-init user data와 `cloud` 관리 사용자의 공개키를 주입한다. ISO를 연결한 뒤 스크립트가 `CDROM` 볼륨을 읽어 kubeadm·kubelet·kubectl 및 컨테이너 이미지를 설치하고, 외부 etcd 역할은 ISO에서 etcd를 설치한다. | cloud-init, `cloud` SSH, `/opt/bin`, CD-ROM 마운트, containerd CRI를 기존 CKS 계약에 맞춘다. [ISO 연결](https://github.com/ablecloud-team/ablestack-cloud/blob/405093db40a88eec2ad3924897aed9b3f4b8f711/plugins/integrations/kubernetes-service/src/main/java/com/cloud/kubernetes/cluster/actionworkers/KubernetesClusterActionWorker.java#L707-L757) · [worker](https://github.com/ablecloud-team/ablestack-cloud/blob/405093db40a88eec2ad3924897aed9b3f4b8f711/plugins/integrations/kubernetes-service/src/main/resources/conf/k8s-node.yml#L21-L239) · [control](https://github.com/ablecloud-team/ablestack-cloud/blob/405093db40a88eec2ad3924897aed9b3f4b8f711/plugins/integrations/kubernetes-service/src/main/resources/conf/k8s-control-node.yml#L22-L255) · [etcd](https://github.com/ablecloud-team/ablestack-cloud/blob/405093db40a88eec2ad3924897aed9b3f4b8f711/plugins/integrations/kubernetes-service/src/main/resources/conf/etcd-node.yml#L21-L134) |

Mold 소스에는 Ubuntu 22.04용 CKS 빌더도 있다. 이 빌더의 CloudStack datasource, 게스트 에이전트 및 OS 쪽 containerd 설치 방식을 참고한다. CKS가 부팅 시 주입하는 공개키로 인증한다. Debian 패키지 구성에서 CKS 역할에 필요한 부분을 확인하고 VR·콘솔 프록시·보조 스토리지 VM은 기존 시스템 VM으로 운영한다. [Ubuntu 22.04 CKS 빌더](https://github.com/ablecloud-team/ablestack-cloud/blob/405093db40a88eec2ad3924897aed9b3f4b8f711/tools/appliance/cks/ubuntu/22.04/scripts) · [Debian 시스템 VM 패키지](https://github.com/ablecloud-team/ablestack-cloud/blob/405093db40a88eec2ad3924897aed9b3f4b8f711/tools/appliance/systemvmtemplate/scripts/install_systemvm_packages.sh#L157-L195)

GPU 할당은 컴퓨트 오퍼링이 결정한다. 최초 검증에서 동일한 GPU 오퍼링으로 Debian 기본 worker와 Ubuntu GPU worker를 각각 생성하고 PCI 장치 인식, 게스트 드라이버 상태, Kubernetes GPU 리소스 등록을 단계별로 기록한다.

## 템플릿과 구성 요소

### 두 LTS의 공통 빌드

검토한 Mold 소스에 Ubuntu 24.04 LTS의 KVM Guest OS 매핑은 있고 26.04 LTS 매핑은 확인되지 않았다. 26.04 등록 전 대상 Mold의 Guest OS 유형과 KVM 매핑을 조회한다. 매핑이 없으면 26.04 이름과 KVM 매핑을 추가하는 Mold 변경을 선행한다. [Mold 게스트 OS 마이그레이션](https://github.com/ablecloud-team/ablestack-cloud/blob/405093db40a88eec2ad3924897aed9b3f4b8f711/engine/schema/src/main/resources/META-INF/db/schema-europa-4.23-s4.sql#L204-L206)

1. Canonical의 Ubuntu Server Cloud Image에서 Ubuntu 24.04와 26.04의 amd64 이미지를 날짜와 SHA-256으로 잠그고, Canonical의 서명된 체크섬을 검증한다. Packer QEMU/KVM 공통 빌드에서 버전별 입력 파일로 베이스 이미지, 패키지 소스와 버전, 커널, containerd 및 runc 버전을 지정한다. 최종 배포물은 독립 부팅 가능한 QCOW2로 생성한다. [24.04 Cloud Image](https://cloud-images.ubuntu.com/releases/24.04/release/) · [26.04 Cloud Image](https://cloud-images.ubuntu.com/releases/26.04/release/)
2. 첫 부팅에서 Mold guest network의 DHCP, DNS, 시간 동기화, CloudStack cloud-init datasource와 공개키 주입을 검증한다. `cloud` 사용자의 접근과 CKS에 필요한 sudo 작업을 허용하고 `qemu-guest-agent`, root 볼륨 확장, VirtIO 디스크·NIC, CD-ROM을 지원한다. 이미지 봉인 전에 빌더 자격 증명, SSH 호스트 키, cloud-init 상태, 머신 ID와 네트워크 임시 상태를 초기화한다. [CloudStack datasource](https://docs.cloud-init.io/en/latest/reference/datasources/cloudstack.html)
3. ISO가 기대하는 `/run/containerd/containerd.sock`, CRI 활성화, `systemd` cgroup, `overlay`·`br_netfilter`와 IP forwarding을 맞춘다. `containerd`의 설정 형식, sandbox 이미지 변경, 온라인 전환 조건과 재시작 순서를 실제 Mold user data로 검증한다. Kubernetes 버전별 kubelet·kubeadm·etcd, CNI 및 CSI는 기존 Mold ISO·관리 구성이 공급한다. [Kubernetes 컨테이너 런타임](https://kubernetes.io/docs/setup/production-environment/container-runtimes/) · [Mold ISO 릴리즈](https://github.com/ablecloud-team/ablestack-kubernetes-iso/releases)
4. 스토리지 클라이언트와 커널 지원을 고정한 CSI 릴리즈에 맞춰 포함한다. SharedFS의 NFS·SMB·iSCSI·NVMe-oF용 `nfs-common`, `cifs-utils`, `open-iscsi`, `nvme-cli` 및 필요한 모듈·서비스와 노드별 initiator 식별자를 확인한다. GFS2·RBD는 해당 릴리즈의 노드 마운트·포맷 경로를 기준으로 호스트 패키지 및 커널 모듈 필요 여부를 판정한다. [Mold CSI Epic #2197](https://github.com/ablecloud-team/ablestack-cloud/issues/2197) · [ABLESTACK CSI](https://github.com/ablecloud-team/ablestack-kubernetes-csi)
5. OS별 QEMU 부팅 검사에서 실제 Guest OS 유형, VirtIO, CPU 모델, 펌웨어와 가상 CD-ROM을 확인한다. Canonical은 Ubuntu 26.04 클라우드 이미지에서 amd64v3 기본 전환을 문서화했다. 선택하는 이미지의 CPU 요구사항과 Mold 게스트에 노출되는 CPU 플래그를 확인해 호환 호스트 범위를 명시한다. 커널과 NVIDIA 모듈 조합은 서명 및 Secure Boot 상태까지 검증하고 릴리즈별로 고정한다. [Ubuntu 26.04 LTS 변경사항](https://documentation.ubuntu.com/release-notes/26.04/summary-for-lts-users/)

### GPU worker

- **초기 지원 방식**은 KVM의 물리 NVIDIA GPU PCI 패스스루다. Mold에서 GPU passthrough 프로파일과 수량을 지정한 컴퓨트 오퍼링으로 worker를 생성한다. 호스트 GPU 배치, 장치 재할당과 부족 시 오류는 Mold에서 확인한다. control과 etcd에는 일반 오퍼링을 지정한다. 기존 API의 worker 역할 매핑은 역할에 공통 적용되므로 한 클러스터 안의 별도 CPU/GPU 노드풀은 후속 요구사항으로 다룬다.
- **배포 이미지**는 Ubuntu 버전별 공통 템플릿과 NVIDIA 패스스루 worker 템플릿으로 구성한다. GPU 이미지는 공통 빌드에 검증한 NVIDIA 서버 드라이버와 NVIDIA Container Toolkit을 추가한다. 커널 ABI와 일치하고 서명 검증을 통과한 모듈을 사용하며, 지원 ABI를 고정한 뒤 커널 보안 업데이트를 새 이미지로 재검증해 배포한다. [Canonical NVIDIA 드라이버 설치](https://documentation.ubuntu.com/server/how-to/graphics/install-nvidia-drivers/) · [NVIDIA Container Toolkit](https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/latest/install-guide.html)
- **컨테이너 할당**은 containerd의 CDI와 버전을 고정한 NVIDIA device plugin으로 구현한다. GPU worker에서 `nvidia.com/gpu` 할당을 확인하고, 일반 worker에서의 스케줄링도 검증한다. Toolkit/CDI 설정이 CKS의 ISO 가져오기와 containerd 재시작을 거친 뒤에도 적용되는지 확인한다. Python/CUDA 개발 환경과 프레임워크는 워크로드 OCI 이미지에서 공급한다. [Kubernetes GPU 스케줄링](https://kubernetes.io/docs/tasks/manage-gpus/scheduling-gpus/) · [NVIDIA CDI](https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/latest/cdi-support.html)
- **배포 절차**에 버전을 고정한 GPU device plugin 매니페스트를 내부 레지스트리 기준으로 적용하는 클러스터 단위 단계를 포함한다. 매니페스트에는 GPU worker 선택 조건을 지정한다. 노드에는 패키지 추가 설치나 런타임 수동 수정이 필요 없어야 한다. Mold UI의 GPU 선택과 애드온 자동 설치를 연동할 때는 관리형 애드온 경로의 별도 변경으로 추적한다.
- **후속 지원**은 NVIDIA vGPU와 GPU Operator다. vGPU는 Mold 프로파일, 호스트·게스트 드라이버 호환표, 라이선스/DLS, 유효한 라이선스 상태의 CUDA 연산을 별도 검증한다. GPU Operator 26.7 문서는 두 Ubuntu LTS에서 Kubernetes 1.33~1.37을 대상으로 패스스루 및 vGPU 환경을 다룬다. 이 표로 검증 후보를 선정하고 Mold 지원은 실환경 결과에 따라 표시한다. [NVIDIA GPU Operator 26.7 지원 표](https://docs.nvidia.com/datacenter/cloud-native/gpu-operator/26.7/platform-support.html) · [Mold vGPU 검증 이력](https://github.com/ablecloud-team/ablestack-cloud/pull/2093)

### 리포지터리와 Air Gap의 책임

| 저장소 | 맡는 부분 |
| --- | --- |
| Kubernetes VM 템플릿 | 이미지 빌드, 패키지·커널·GPU 결합 검증, Mold 등록 메타데이터, 릴리즈 매니페스트와 체크섬 |
| Mold | 템플릿 등록과 권한, CKS 역할별 이미지·오퍼링 선택, VM/ISO 수명주기, 관리형 애드온, GPU 배정 |
| Kubernetes ISO와 CSI | Kubernetes·etcd·CNI 등 버전별 ISO 페이로드와 ABLESTACK CSI 설치 및 스토리지 동작 |

Air Gap 등록에는 존 내부에서 접근 가능한 QCOW2 게시 위치 또는 로컬 업로드, 기존 CKS ISO, digest로 고정된 GPU device plugin 및 CUDA 시험 이미지가 필요하다. GPU 패키지는 템플릿 빌드 때 설치한다. OCI 이미지와 매니페스트는 내부 레지스트리나 검증된 오프라인 번들에서 제공한다. NVIDIA 재배포 조건 때문에 공개 이미지에 포함할 수 없는 구성 요소는 승인된 내부 패키지 소스에서 같은 빌드로 조립하고, 배포 채널과 재현 방법을 기록한다. 실행 환경에는 내부 보급 경로를 연결하고 자격 증명은 배포 시점에 주입한다.

기존 ISO의 자동 CSI 설치를 사용한다. GPU 애드온 연동에 Mold 또는 ISO 수정이 필요한 경우 각 Upstream PR로 추적하고, 의존 PR 번호·최소 커밋·실제 검증 조합을 여기에 연결한다.

## 우선순위와 검증

| 우선순위 | 선행 | 완료 산출물 |
| --- | --- | --- |
| P0 | 설계 검토 | 두 OS의 KVM/amd64 공통 이미지와 재현 가능한 입력 잠금, OS별 부팅·패키지 검사와 Mold 등록/선택 절차 |
| P0 | 공통 이미지 | Debian 및 두 Ubuntu 이미지로 CKS 기준 시나리오를 재현하고, 호환성 문제가 있는 경우 담당 저장소와 수정 경로를 식별 |
| P1 | 공통 이미지와 기준 검증 | NVIDIA 패스스루 worker 이미지, 오프라인 GPU 애드온, 두 OS의 GPU 배정·Pod 연산·노드 수명주기 검증 |
| P1 | CPU·GPU 수용 기준 통과 | 버전별 빌드 메타데이터와 검사 기록을 첨부한 공식 릴리즈 |
| P2 | 패스스루 검증 | vGPU/DLS, GPU Operator 및 별도 GPU 노드풀 요구사항 검토 |

1. **등록과 부팅**. 192 테스트 대역에서 두 Ubuntu 버전의 이미지를 Zone에 등록한다. Mold UI/API의 역할별 선택, UUID와 실제 VM 이미지 일치, DHCP·DNS·SSH·게스트 에이전트, datasource, root 볼륨 확장 및 ISO 감지를 확인한다. 기본 옵션으로 생성한 Debian 클러스터도 비교한다.
2. **CKS 수명주기**. 각 Ubuntu 버전에서 control과 worker를 배포하고, HA 및 외부 etcd 선택 경로를 검증한다. Node Ready, CoreDNS/CNI, Pod와 Service 통신, `kubectl` 연결, Mold의 start/stop, worker 확장·축소와 재배치, ISO 기반의 지원 패치 업그레이드, 삭제를 확인한다. ISO 버전과 QCOW2 리비전을 기록한다. 변경한 QCOW2는 새 템플릿 UUID로 배포한다. 기존 클러스터의 OS 변경은 워크로드 이동 및 노드 교체 경로로 검증한다.
3. **Air Gap/CSI**. 인터넷 egress를 차단한 상태에서 CSI 포함 ISO로 신규 클러스터를 생성하고 CNI 및 CSI 준비 상태를 확인한다. GFS2·RBD와 SharedFS의 지원 프로토콜별 PVC에 쓰기·읽기, 재마운트 후 데이터 유지를 확인한다. NVMe-oF는 기존 CSI 릴리즈의 비 CHAP 지원 범위를 적용한다. 우선 기준은 검증 이력이 있는 [1.37.1 CSI 포함 ISO](https://github.com/ablecloud-team/ablestack-kubernetes-iso/releases/tag/k8s-v1.37.1-mold-cks-csi-amd64-r1-1e67739b)이며, 공개 기본 ISO의 1.35.12·1.36.8·1.37.4는 CKS 호환 후보로 검증한다. [공개 기본 ISO](https://github.com/ablecloud-team/ablestack-kubernetes-iso/releases)
4. **GPU**. 두 Ubuntu 버전에서 Mold 오퍼링과 GPU 장치 할당을 확인하고 VM에서 PCI ID와 `nvidia-smi`, 노드에서 Capacity/Allocatable `nvidia.com/gpu`를 수집한다. GPU를 요청하는 Pod에서 CUDA 벡터 연산을 실행해 결과를 검증한다. 일반 오퍼링 노드의 스케줄링과 GPU가 부족할 때의 Pending을 확인한다. 재부팅, worker 교체·추가 후 리소스와 장치 재할당을 재검증한다. 실행 중인 GPU Pod가 설정 재적용 후에도 GPU 접근을 유지하는지 확인한다.
5. **실패·롤백**. 지원 CPU/펌웨어와 GPU 용량이 부족할 때 진단 가능해야 한다. GPU 플러그인 실패 시 CPU 워크로드와 CKS 기본 부트스트랩의 동작을 확인한다. 이미지 회귀가 있으면 새 등록 UUID를 사용 목록에서 제외하고 기존 검증 이미지로 새 노드를 배포한다. 테스트 자원은 실행별로 식별한다.

릴리즈에는 실제로 통과한 `Mold 커밋 × ISO 태그 × Ubuntu/커널 × GPU/드라이버 × 클러스터 역할` 조합을 명시한다. QCOW2, 파일 SHA-256, OS/패키지 입력과 빌드 커밋, SBOM, Mold 등록용 메타데이터, 시험 결과를 게시한다. 압축된 운반용 파일이 있는 경우 해제·SHA-256 확인 후 등록에 사용할 QCOW2를 명시하며, 다운로드한 릴리즈 파일로 Zone 등록을 재검증한다.
