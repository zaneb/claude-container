ARG FEDORA_VERSION=latest
FROM registry.fedoraproject.org/fedora:${FEDORA_VERSION}

RUN dnf install -y wget2 jq socat bubblewrap

COPY packages.txt /opt/packages.txt
RUN dnf install -y $(cat /opt/packages.txt)
RUN git config --system fsmonitor.socketDir /tmp/claude/fsmonitor

COPY settings.json /etc/claude-code/managed-settings.json

ARG UID=1000
ARG GID=1000
RUN groupadd -g "${GID}" claude && useradd -u "${UID}" -g "${GID}" -m claude
COPY sudoers /etc/sudoers.d/claude
USER claude:claude
ENV BASH_ENV=/home/claude/.bash_environment
COPY environment $BASH_ENV

ENV PATH=/home/claude/.local/bin:/usr/local/bin:/usr/bin
ARG VERSION=latest
COPY --chmod=755 install.sh /tmp/
RUN /tmp/install.sh "${VERSION}"

RUN mkdir /home/claude/.config
WORKDIR /projects
ENV CLAUDE_CODE_ENABLE_GATEWAY_MODEL_DISCOVERY=1 DISABLE_TELEMETRY=1 DISABLE_ERROR_REPORTING=1 DISABLE_FEEDBACK_COMMAND=1 CLAUDE_CODE_DISABLE_FEEDBACK_SURVEY=1 DISABLE_AUTOUPDATER=1
ENTRYPOINT ["/home/claude/.local/bin/claude"]
