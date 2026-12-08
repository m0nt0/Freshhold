ARG IMAGE=containers.intersystems.com/intersystems/supplychainorchestrator-community:2026.1-1.7.3
FROM ${IMAGE}
# Same image as intersystems/supplychainorchestrator-community:2026.1-1.7.3 (only reachable on the ISC registry)
WORKDIR /home/irisowner/crunchco
# Docker builds (Compose, Developer Cloud) get the demo account sam / sam; IPM installs do not
ENV FRESHHOLD_DEMO_USER=1
COPY --chown=irisowner:irisowner src ./src
COPY --chown=irisowner:irisowner iris.script .
COPY --chown=irisowner:irisowner web ./web
RUN iris start IRIS && iris session IRIS < iris.script && iris stop IRIS quietly
# IRIS serves no default page for a static web app: send /crunchco/ to the dashboard
RUN echo 'RedirectMatch ^/crunchco/?$ /crunchco/index.html' >> /usr/irissys/httpd/conf/httpd-local.conf
