FROM docker.io/rockylinux/rockylinux:10

ARG RPM=pstcli-4.3.0.0.1661.x86_64.release.rpm

COPY bin/${RPM} /tmp/${RPM}

RUN dnf -y install --setopt=install_weak_deps=False --nogpgcheck \
        /tmp/${RPM} \
        libxcrypt-compat \
        ca-certificates \
        jq \
        less \
    && dnf clean all \
    && rm -f /tmp/${RPM} \
    && rm -rf /var/cache/dnf

WORKDIR /work
ENTRYPOINT ["/usr/bin/pstcli"]
