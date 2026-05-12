FROM node:20-alpine

WORKDIR /app
COPY package.json .
RUN npm install --production
COPY src/ src/

# Don't run as root
USER node

EXPOSE 3000
CMD ["node", "src/index.js"]
