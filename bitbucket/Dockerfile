# Image of the Bitbucket Pipe. Build it with shipped-push.sh and LICENSE copied next to this file
# (the pipe repository on Bitbucket has them at its root).
FROM alpine:3.25
RUN apk add --no-cache bash coreutils curl git jq openssl
COPY shipped-push.sh pipe.sh LICENSE /
RUN chmod 0755 /pipe.sh /shipped-push.sh
ENTRYPOINT ["/pipe.sh"]
