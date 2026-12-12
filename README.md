# ABLESTACK Kubernetes VM 템플릿

Mold Kubernetes Service(CKS)용 Ubuntu 24.04 LTS·26.04 LTS KVM/amd64 VM 템플릿 프로젝트입니다. 기존 CKS의 노드 생성 및 운영 기능과 NVIDIA GPU worker를 지원하는 것을 목표로 합니다.

구현 범위, Mold 등록 방식, Air Gap 및 릴리즈 검증 기준은 [구현 설계](docs/ubuntu-cks-gpu-template.ko.md)와 [Epic #1](https://github.com/ablecloud-team/ablestack-kubernetes-template/issues/1)에 기록합니다. 현재 단계는 설계 검토입니다.

Kubernetes 바이너리, CNI 및 ABLESTACK CSI 페이로드는 [Kubernetes ISO](https://github.com/ablecloud-team/ablestack-kubernetes-iso) 릴리즈를 사용합니다. VM 템플릿은 OS, 게스트 도구와 노드 런타임을 제공합니다.
