# fedora-bootc-images

[Fedora bootc](https://docs.fedoraproject.org/en-US/bootc/) images for the servers in my homelab,
built daily and published to `ghcr.io/spktra`.

| Image | Built from | Purpose |
| --- | --- | --- |
| `fedora-bootc-base` | `quay.io/fedora/fedora-bootc` | tailscale, wireguard, cloud-init, vim |
| `fedora-bootc-podman` | base | podman / quadlet container host |
| `fedora-bootc-k3s-server` | base | k3s control-plane node |
| `fedora-bootc-k3s-agent` | base | k3s worker node |

Each image is tagged `<fedora version>` and `<fedora version>-<YYYYMMDD>`, e.g. `fedora-bootc-k3s-server:45-20261203`.

## Layout

```
base/Containerfile
podman/Containerfile
k3s/Containerfile        # targets: k3s-server, k3s-agent
k3s/common/              # files copied into both k3s images
k3s/server/              # files copied into the server image only
k3s/agent/               # files copied into the agent image only
Makefile                 # used by CI and for local builds
```

The Fedora version is a build argument (`FEDORA_VERSION`), not a directory, so adding a release
is a one-line change to the matrix in `.github/workflows/build.yml`.

## Building locally

```sh
make                              # all images, default Fedora version
make k3s-server FEDORA_VERSION=44
make K3S_VERSION=v1.37.3+k3s1 k3s-agent
```

## k3s nodes

- The k3s binary (pinned by `K3S_VERSION`, checksum verified) lives in `/usr/bin`, so it is
  upgraded together with the OS by `bootc upgrade`. `kubectl`, `crictl` and `ctr` are symlinks to it.
- SELinux policy comes from Rancher's `k3s-selinux` (coreos build) package.
- Server images ship `/etc/rancher/k3s/config.yaml.d/00-cilium.yaml`
  (`flannel-backend: none`, `disable-kube-proxy`, `disable-network-policy`), so a CNI such as Cilium
  has to be installed after the first server comes up.
- The services (`k3s.service` / `k3s-agent.service`) are **not enabled** by default. Node specific
  settings go in `/etc/rancher/k3s/config.yaml`, typically via cloud-init:

```yaml
#cloud-config
# first server
write_files:
  - path: /etc/rancher/k3s/config.yaml
    content: |
      cluster-init: true
      token: <shared secret>
      tls-san:
        - k3s.example.lan
runcmd:
  - systemctl enable --now k3s
```

```yaml
#cloud-config
# agent
write_files:
  - path: /etc/rancher/k3s/config.yaml
    content: |
      server: https://k3s.example.lan:6443
      token: <shared secret>
runcmd:
  - systemctl enable --now k3s-agent
```

Additional servers use `server:` + `token:` like an agent, but enable `k3s` instead of `k3s-agent`.

### Updates and reboots

On k3s nodes, `bootc-fetch-apply-updates.timer` only **downloads and stages** new images
(`bootc upgrade`, without `--apply`); nodes never reboot by themselves. Rebooting into the
staged image is left to [kured](https://kured.dev), which takes a cluster-wide lock, so one
node at a time is cordoned, drained, rebooted and uncordoned.

The images ship `/usr/libexec/bootc-reboot-required`, which exits 0 while an update is staged.
kured runs it on the host as its reboot sentinel. Install kured with the k3s Helm controller by
placing this on a server in `/var/lib/rancher/k3s/server/manifests/kured.yaml`:

```yaml
apiVersion: helm.cattle.io/v1
kind: HelmChart
metadata:
  name: kured
  namespace: kube-system
spec:
  repo: https://kubereboot.github.io/charts
  chart: kured
  targetNamespace: kube-system
  valuesContent: |-
    configuration:
      rebootSentinelCommand: /usr/libexec/bootc-reboot-required
      period: 1h
      # optional maintenance window
      # startTime: "02:00"
      # endTime: "05:00"
      # timeZone: Europe/Stockholm
```

kured reboots nodes in any order. That is fine for Fedora and k3s patch updates, but roll out
k3s **minor** version bumps (e.g. 1.37 → 1.38) servers first: the kubelet on an agent must
never be newer than the API server.
