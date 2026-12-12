# Ubuntu CKS QCOW2 빌드

## 입력과 산출물

`locks/24.04.json`과 `locks/26.04.json`은 Canonical Cloud Image의 날짜·SHA-256, APT 스냅샷, 커널, containerd와 runc 버전을 고정한다. Ubuntu 26.04는 Canonical이 별도 제공하는 `amd64` 이미지 계열을 사용한다. [Canonical 이미지 아키텍처](https://ubuntu.com/docs/public-images/public-images-reference/artifacts/) · [서명 검증](https://ubuntu.com/docs/public-images/public-images-how-to/verify-image-checksum/) · [APT 스냅샷](https://snapshot.ubuntu.com/)

빌드 호스트는 Packer, QEMU, `qemu-img`, KVM, `xorriso`와 Bash, Python 3, GnuPG, curl, jq 및 OpenSSH 클라이언트가 필요하다. Canonical Cloud Images, APT 스냅샷과 Packer 플러그인에 접근할 수 있어야 한다. `CKS_ACCELERATOR=tcg`를 사용하면 소프트웨어 에뮬레이션 환경에서 빌드할 수 있으며, QA에서는 대상 KVM 호스트에서 다시 부팅한다.

```sh
./scripts/build-template.sh 24.04 out/24.04
./scripts/build-template.sh 26.04 out/26.04
(cd out/24.04 && sha256sum --check SHA256SUMS)
(cd out/26.04 && sha256sum --check SHA256SUMS)
```

출력 디렉터리는 새 경로를 지정한다. 기본 다운로드 캐시는 `~/.cache/ablestack-cks-template`이며 `CKS_DOWNLOAD_CACHE`로 지정할 수 있다. 산출물에는 단독 QCOW2, `manifest.json`, `packages.tsv`, CycloneDX SBOM 및 검증용 체크섬과 Canonical 서명 파일이 포함된다.

## 게스트 검증

```sh
./scripts/smoke-template.py out/24.04/ablestack-cks-ubuntu-24.04-amd64.qcow2 out/24.04-smoke
./scripts/smoke-template.py out/26.04/ablestack-cks-ubuntu-26.04-amd64.qcow2 out/26.04-smoke
```

각 테스트는 디스크를 확장한 두 개의 임시 오버레이로 VM을 부팅한다. 서로 다른 NoCloud SSH 키가 적용되는지 확인하고, 시스템 ID·SSH 호스트 키·iSCSI와 NVMe-oF initiator를 비교한다. QEMU guest agent, VirtIO 블록 장치, ISO9660의 `CDROM` 레이블, filesystem 확장, 모듈·스토리지 도구와 containerd CRI를 검사한다. `--accelerator tcg`로 소프트웨어 에뮬레이션을 선택할 수 있다.

Mold에서 QCOW2를 등록할 때 Manifest의 Guest OS 이름, `KVM`, `QCOW2`와 `forcks=true`를 지정한다. CKS 클러스터 생성은 CloudStack datasource에서 공개키와 user data를 받아 `cloud`로 구성한다. Kubernetes 바이너리, CNI 및 CSI는 [기존 ISO 릴리즈](https://github.com/ablecloud-team/ablestack-kubernetes-iso/releases)가 공급한다. Air Gap용 게스트 패키지는 빌드 시 설치하며, 커널 변경은 이미지 재빌드로 배포한다.

[구현 이슈 #3](https://github.com/ablecloud-team/ablestack-kubernetes-template/issues/3)

Mold KVM은 VM의 DMI 제품명으로 ABLESTACK CELL Hypervisor를 제공합니다. 템플릿은 cloud-init을 활성화하고 이 제품명이 확인되면 부팅 시 CloudStack 단일 데이터소스를 선택합니다. 로컬 빌드와 시험은 NoCloud 시드를 사용합니다.

### 격리 네트워크의 CKS 생성

CKS 생성에서 Pod CIDR은 게스트 네트워크, Kubernetes Service CIDR 및 Mold 관리망과 겹치지 않게 지정합니다. HA 구성에서는 각 노드가 Mold API와 Kubernetes API의 HA 주소 및 TCP 6443에 도달해야 합니다. 192 Air Gap 검증에는 이 두 내부 경로만 egress로 허용하고 인터넷 경로를 차단했습니다.

ABLESTACK CSI Node Pod는 호스트 네트워크에서 자체 iSCSI 데몬을 실행합니다. Ubuntu CKS 이미지는 iSCSI 클라이언트 패키지와 커널 모듈을 포함하고, CSI가 제어 소켓을 사용할 수 있도록 호스트 iSCSI 서비스와 소켓을 마스킹합니다.

### NVIDIA 패스스루 worker

물리 NVIDIA GPU 패스스루 오퍼링에 사용할 worker 이미지는 다음과 같이 빌드합니다. 빌드 머신에서 Canonical 및 NVIDIA 패키지 소스에 연결할 수 있어야 합니다.

```bash
./scripts/build-template.sh 24.04 ./out/24.04-nvidia nvidia
./scripts/build-template.sh 26.04 ./out/26.04-nvidia nvidia
```

GPU 이미지의 패키지 버전과 서명된 커널 모듈 조합은 `locks/nvidia.json`에 고정합니다. Mold에서 GPU 프로파일과 수량을 지정한 컴퓨트 오퍼링 및 NVIDIA 템플릿을 worker 역할에 지정합니다. 전체 GPU 패스스루에는 MIG 모드가 꺼진 물리 카드를 사용합니다. A100에 MIG 모드만 켜져 있으면 인스턴스가 준비될 때까지 CUDA 장치를 할당할 수 없습니다. control·etcd에는 기본 템플릿과 일반 오퍼링을 사용합니다.

Air Gap 빌드에는 `CKS_GPU_OCI_DIR`로 OCI 아카이브 위치를 전달합니다. 파일 이름과 amd64 manifest digest는 잠금 파일에 기록돼 있습니다. CUDA 검증용 아카이브를 함께 두면 두 이미지를 첫 부팅에서 containerd에 가져옵니다.

```bash
CKS_GPU_OCI_DIR=/path/to/oci   ./scripts/build-template.sh 24.04 ./out/24.04-nvidia-airgap nvidia
kubectl label node <gpu-worker> ablestack.io.node-restriction.kubernetes.io/nvidia-worker=true
kubectl apply -f manifests/nvidia-device-plugin-airgap.yaml
kubectl apply -f manifests/cuda-vectoradd-airgap.yaml
kubectl logs pod/cks-cuda-vectoradd
```

Mold 관리 모드에서는 CKS가 실제 NVIDIA 패스스루 GPU를 받은 호환 worker를 표시하고 플러그인과 RuntimeClass를 적용합니다. 수동으로 관리할 때는 GPU worker에만 위 라벨을 붙인 후 매니페스트를 적용합니다. GPU Operator 또는 GitOps를 사용할 때는 Mold에서 외부 관리를 선택합니다. GPU device plugin은 `nvidia.com/gpu`를 알리고, CUDA 검증 Pod는 GPU 하나를 요청합니다. node init 시 가져오는 OCI 이미지의 digest는 빌드 매니페스트의 `embedded_images`에서 확인합니다.
