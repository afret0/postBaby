FROM scratch
COPY server /server
EXPOSE 8090
ENTRYPOINT ["/server"]
CMD ["-config", "/data/config.json"]