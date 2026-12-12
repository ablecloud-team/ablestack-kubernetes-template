# ABLESTACK Kubernetes VM 템플릿

Mold Kubernetes Service(CKS)에서 사용하는 Ubuntu 24.04 LTS·26.04 LTS KVM/amd64 VM 템플릿입니다. 기본 프로필은 control plane, 일반 worker, 외부 etcd에 사용합니다. NVIDIA 프로필은 물리 GPU 패스스루 worker에 사용합니다.

| Ubuntu | 커널 ABI | NVIDIA worker 드라이버 |
| --- | --- | --- |
| 24.04 LTS | `6.8.0-147-generic` | 580.178.04 |
| 26.04 LTS | `7.0.0-44-generic` | 580.196.07 |

두 OS에서 실제 Mold에 역할별 이미지를 배치했고, 인터넷 egress를 차단한 신규 클러스터에서 Kubernetes 1.37.1 CSI 포함 ISO로 ABLESTACK CSI 자동 설치를 확인했습니다. GFS2·RBD 및 SharedFS의 NFS·SMB·iSCSI·NVMe-oF PVC와 NVIDIA A100의 CUDA를 검증했습니다. 검증 조합과 제한 사항은 [v0.1.0 릴리즈 가이드](docs/releases/v0.1.0.ko.md)를 참고하세요.

- [빌드와 시험](docs/build.ko.md)
- [Mold 등록과 롤백](docs/releases/v0.1.0.ko.md)
- [공개 릴리즈와 무결성 메타데이터](https://github.com/ablecloud-team/ablestack-kubernetes-template/releases/tag/v0.1.0)
- [구현 설계](docs/ubuntu-cks-gpu-template.ko.md)와 [Epic #1](https://github.com/ablecloud-team/ablestack-kubernetes-template/issues/1)

Kubernetes 바이너리, CNI, ABLESTACK CSI는 [Kubernetes ISO](https://github.com/ablecloud-team/ablestack-kubernetes-iso/releases)가 공급합니다. 이 리포지터리는 게스트 OS, 노드 런타임 및 GPU 애드온 매니페스트를 제공합니다.
