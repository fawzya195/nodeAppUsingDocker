# 1111111111111

# ARG NODE_ENV
# RUN if [ "$NODE_ENV" = "production" ]; then \
#     npm ci --only=production; \
# else \
#     npm install; \
# fi
# CMD ["npm", "start"] it ne override the command in docker-compose-dev.yml

FROM node:22 as base

FROM base as development
WORKDIR /app
COPY package*.json ./
RUN npm install
COPY . .
EXPOSE 3000
CMD ["npm", "run", "dev"]

FROM base as production
WORKDIR /app
COPY package*.json ./
RUN npm ci --only=production
COPY . .
EXPOSE 3000
CMD ["npm", "start"]


