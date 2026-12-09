FROM dart:stable AS build
WORKDIR /src
COPY bin/ bin/
RUN dart compile exe bin/bridge.dart -o /lettlist-bridge

FROM debian:bookworm-slim
COPY --from=build /lettlist-bridge /usr/local/bin/lettlist-bridge
ENV LETTLIST_BRIDGE_DATA=/data
EXPOSE 4535
ENTRYPOINT ["/usr/local/bin/lettlist-bridge"]
