FROM fedora:43

LABEL maintainer="Abhishek Bose" \
      version="0.3"

RUN dnf install -y fio python3 python3-pip \
    && dnf clean all \
    && rm -rf /var/cache/dnf

# The client pod invokes: sh /split_fio_logs.sh <summary.json>
COPY split_fio_logs.sh /split_fio_logs.sh
RUN chmod 0755 /split_fio_logs.sh

# Default to a non-root user. OpenShift assigns an arbitrary UID at runtime;
# this keeps the image non-root on plain Kubernetes as well.
USER 1001

CMD ["fio", "--version"]
