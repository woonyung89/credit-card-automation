FROM node:22-alpine

RUN apk add --no-cache qpdf && \
    npm install -g n8n

EXPOSE 5678

ENTRYPOINT ["n8n"]
CMD ["start"]

USER node