# Amazon Q VSCode 扩展 - API 接口和 Token 分析

## 一、API 客户端架构

### 1. 两种认证方式

Amazon Q 扩展支持两种认证方式：

#### SSO 认证（Bearer Token）
- **客户端类**: `CodeWhispererStreaming`
- **包路径**: `@amzn/codewhisperer-streaming`
- **方法**: `chatSso()`
- **Token 获取**: 通过 `AuthUtil.instance.getBearerToken()` 获取

#### IAM 认证（AWS Credentials）
- **客户端类**: `QDeveloperStreaming`
- **包路径**: `@amzn/amazon-q-developer-streaming-client`
- **方法**: `chatIam()`
- **凭证获取**: 通过 `AuthUtil.instance.getCredentials()` 获取

### 2. 核心代码位置

```12:25:packages/core/src/shared/clients/codewhispererChatClient.ts
export async function createCodeWhispererChatStreamingClient(): Promise<CodeWhispererStreaming> {
    const bearerToken = await AuthUtil.instance.getBearerToken()
    const cwsprConfig = getCodewhispererConfig()
    const streamingClient = new CodeWhispererStreaming({
        region: cwsprConfig.region,
        endpoint: cwsprConfig.endpoint,
        token: { token: bearerToken },
        customUserAgent: getUserAgent(),
        retryStrategy: new ConfiguredRetryStrategy(1, (attempt: number) => 500 + attempt ** 10),
    })
    return streamingClient
}
```

```12:25:packages/core/src/shared/clients/qDeveloperChatClient.ts
export async function createQDeveloperStreamingClient(): Promise<QDeveloperStreaming> {
    const cwsprConfig = getCodewhispererConfig()
    const credentials = await AuthUtil.instance.getCredentials()
    const streamingClient = new QDeveloperStreaming({
        region: cwsprConfig.region,
        endpoint: cwsprConfig.endpoint,
        credentials: credentials,
        customUserAgent: getUserAgent(),
        retryStrategy: new ConfiguredRetryStrategy(0, (attempt: number) => 500 + attempt ** 10),
    })
    return streamingClient
}
```

## 二、API 端点（Endpoints）

### 1. SSO 认证端点（CodeWhisperer Streaming）

**服务名称**: `amazoncodewhispererstreamingservice`

**端点格式**:
- 标准: `https://amazoncodewhispererstreamingservice.{region}.amazonaws.com`
- FIPS: `https://amazoncodewhispererstreamingservice-fips.{region}.amazonaws.com`
- 中国区: `https://amazoncodewhispererstreamingservice.{region}.amazonaws.com.cn`

**支持的区域**: 所有 AWS 标准区域（us-east-1, eu-central-1, ap-southeast-1 等）

### 2. IAM 认证端点（Q Developer Streaming）

**服务名称**: `amazonqdeveloperstreamingservice`

**端点格式**:
- 标准: `https://amazonqdeveloperstreamingservice.{region}.amazonaws.com`
- FIPS: `https://amazonqdeveloperstreamingservice-fips.{region}.amazonaws.com`
- 中国区: `https://amazonqdeveloperstreamingservice.{region}.amazonaws.com.cn`

**支持的区域**: 所有 AWS 标准区域

### 3. 区域配置端点

```42:45:packages/core/src/codewhisperer/region/regionProfileManager.ts
const endpoints = createConstantMap({
    'us-east-1': 'https://q.us-east-1.amazonaws.com/',
    'eu-central-1': 'https://q.eu-central-1.amazonaws.com/',
})
```

**注意**: 这些是用于获取区域配置的端点，不是流式 API 端点。

### 4. 默认配置

```36:39:packages/core/src/codewhisperer/region/regionProfileManager.ts
export const defaultServiceConfig: CodeWhispererConfig = {
    region: 'us-east-1',
    endpoint: 'https://codewhisperer.us-east-1.amazonaws.com/',
}
```

## 三、Token 获取和管理

### 1. Bearer Token 获取流程

```252:276:packages/core/src/codewhisperer/util/authUtil.ts
@withTelemetryContext({ name: 'getBearerToken', class: authClassName })
public async getBearerToken(): Promise<string> {
    await this.restore()

    if (this.conn === undefined) {
        throw new ToolkitError('No connection found', { code: 'NoConnection' })
    }

    if (!isSsoConnection(this.conn)) {
        throw new ToolkitError('Connection is not an SSO connection', { code: 'BadConnectionType' })
    }

    try {
        const bearerToken = await this.conn.getToken()
        return bearerToken.accessToken
    } catch (err) {
        if (err instanceof ProfileNotFoundError) {
            // Expected that connection would be deleted by conn.getToken()
            focusAmazonQPanel.execute(placeholder, 'profileNotFoundSignout').catch((e) => {
                getLogger().error('focusAmazonQPanel failed: %s', e)
            })
        }
        throw err
    }
}
```

### 2. Token 存储位置

#### SSO Token 缓存
- **路径**: `~/.aws/sso/cache/`
- **格式**: JSON 文件，文件名是 SHA1 哈希
- **内容**: 包含 `accessToken`, `refreshToken`, `expiresAt` 等

#### VS Code SecretStorage
- **平台**: macOS 使用钥匙串，Windows 使用 Windows Credential Manager
- **键名格式**: `codecatalyst.pat.{username}` 等

### 3. Token 刷新机制

```134:139:packages/amazonq/src/lsp/auth.ts
public startTokenRefreshInterval(pollingTime: number = oneMinute / 2) {
    const interval = setInterval(async () => {
        await this.refreshConnection().catch((e) => this.logRefreshError(e))
    }, pollingTime)
    return interval
}
```

**默认刷新间隔**: 30 秒（`oneMinute / 2`）

### 4. Token 加密传输

Token 在发送到 Language Server 时会被加密：

```141:158:packages/amazonq/src/lsp/auth.ts
private async createUpdateBearerCredentialsRequest(token: string): Promise<UpdateCredentialsParams> {
    const bearerCredentials = { token }
    const payload = new TextEncoder().encode(JSON.stringify({ data: bearerCredentials }))

    const jwt = await new jose.CompactEncrypt(payload)
        .setProtectedHeader({ alg: 'dir', enc: 'A256GCM' })
        .encrypt(encryptionKey)

    return {
        data: jwt,
        metadata: {
            sso: {
                startUrl: AuthUtil.instance.startUrl,
            },
        },
        encrypted: true,
    }
}
```

**加密算法**: JWE (JSON Web Encryption)
- **算法**: `dir` (Direct Key Agreement)
- **加密**: `A256GCM` (AES-256-GCM)

## 四、API 请求流程

### 1. Chat 请求流程（SSO）

```64:83:packages/core/src/codewhispererChat/clients/chat/v0/chat.ts
async chatSso(chatRequest: GenerateAssistantResponseRequest): Promise<GenerateAssistantResponseCommandOutput> {
    const client = await createCodeWhispererChatStreamingClient()

    if (this.sessionId !== undefined && chatRequest.conversationState !== undefined) {
        chatRequest.conversationState.conversationId = this.sessionId
    }

    const response = await client.generateAssistantResponse(chatRequest)
    if (!response.generateAssistantResponseResponse) {
        throw new ToolkitError(
            `Empty chat response. Session id: ${this.sessionId} Request ID: ${response.$metadata.requestId}`
        )
    }

    this.sessionId = response.conversationId

    UserWrittenCodeTracker.instance.onQFeatureInvoked()

    return response
}
```

### 2. Chat 请求流程（IAM）

```42:62:packages/core/src/codewhispererChat/clients/chat/v0/chat.ts
async chatIam(chatRequest: SendMessageRequest): Promise<SendMessageCommandOutput> {
    const client = await createQDeveloperStreamingClient()

    const response = await client.sendMessage(chatRequest)
    if (!response.sendMessageResponse) {
        throw new ToolkitError(
            `Empty chat response. Session id: ${this.sessionId} Request ID: ${response.$metadata.requestId}`
        )
    }

    const responseStream = response.sendMessageResponse
    for await (const event of responseStream) {
        if ('messageMetadataEvent' in event) {
            this.sessionId = event.messageMetadataEvent?.conversationId
            break
        }
    }

    UserWrittenCodeTracker.instance.onQFeatureInvoked()
    return response
}
```

## 五、请求参数结构

### 1. GenerateAssistantResponseRequest (SSO)

**类型定义**: `@amzn/codewhisperer-streaming`

**主要字段**:
- `conversationState`: 会话状态
  - `conversationId`: 会话 ID（可选，用于继续对话）
- `message`: 用户消息
- `additionalContent`: 附加内容（代码、文档等）
- `userIntent`: 用户意图
- `cursorState`: 光标状态（用于代码上下文）

### 2. SendMessageRequest (IAM)

**类型定义**: `@amzn/amazon-q-developer-streaming-client`

**主要字段**:
- `message`: 用户消息
- `conversationId`: 会话 ID（可选）
- `additionalContent`: 附加内容

### 3. 请求头（Headers）

#### SSO 认证请求头
```
Authorization: Bearer {bearerToken}
Content-Type: application/x-amz-json-1.0
X-Amz-Target: AmazonCodeWhispererStreamingService.GenerateAssistantResponse
```

#### IAM 认证请求头
```
Authorization: AWS4-HMAC-SHA256 Credential={accessKeyId}/{date}/{region}/codewhisperer/aws4_request, SignedHeaders=host;x-amz-date, Signature={signature}
Content-Type: application/x-amz-json-1.0
X-Amz-Target: AmazonQDeveloperStreamingService.SendMessage
X-Amz-Date: {timestamp}
```

## 六、响应结构

### 1. GenerateAssistantResponseCommandOutput (SSO)

**主要字段**:
- `$metadata`: 请求元数据
  - `requestId`: 请求 ID
  - `httpStatusCode`: HTTP 状态码
- `generateAssistantResponseResponse`: 流式响应
  - `conversationId`: 会话 ID
  - `messageMetadataEvent`: 消息元数据事件
  - `contentBlockDeltaEvent`: 内容块增量事件（流式）
  - `contentBlockDoneEvent`: 内容块完成事件

### 2. SendMessageCommandOutput (IAM)

**主要字段**:
- `$metadata`: 请求元数据
- `sendMessageResponse`: 流式响应
  - `messageMetadataEvent`: 消息元数据事件
  - `contentBlockDeltaEvent`: 内容块增量事件

## 七、实际 API 调用示例

### 1. 获取 Bearer Token

```typescript
// 1. 获取连接
const conn = AuthUtil.instance.conn

// 2. 验证是 SSO 连接
if (!isSsoConnection(conn)) {
    throw new Error('Not SSO connection')
}

// 3. 获取 Token
const tokenResult = await conn.getToken()
const bearerToken = tokenResult.accessToken
```

### 2. 创建客户端并发送请求

```typescript
// SSO 方式
const client = await createCodeWhispererChatStreamingClient()
const request: GenerateAssistantResponseRequest = {
    message: {
        text: "Hello, how can I help you?"
    },
    conversationState: {
        conversationId: sessionId // 可选
    }
}
const response = await client.generateAssistantResponse(request)

// IAM 方式
const client = await createQDeveloperStreamingClient()
const request: SendMessageRequest = {
    message: {
        text: "Hello, how can I help you?"
    },
    conversationId: sessionId // 可选
}
const response = await client.sendMessage(request)
```

## 八、关键发现

### 1. 端点发现

- **SSO 端点**: `amazoncodewhispererstreamingservice.{region}.amazonaws.com`
- **IAM 端点**: `amazonqdeveloperstreamingservice.{region}.amazonaws.com`
- **配置端点**: `q.{region}.amazonaws.com` (用于获取区域配置)

### 2. Token 生命周期

- **获取**: 通过 SSO 连接获取
- **刷新**: 每 30 秒自动刷新
- **存储**: `~/.aws/sso/cache/` 目录
- **加密**: 传输到 Language Server 时使用 JWE 加密

### 3. 认证方式选择

- **SSO 连接**: 使用 `CodeWhispererStreaming` 客户端和 `chatSso()` 方法
- **IAM 连接**: 使用 `QDeveloperStreaming` 客户端和 `chatIam()` 方法
- **自动选择**: 根据连接类型自动选择

### 4. 流式响应处理

两个 API 都返回流式响应，需要迭代处理：

```typescript
for await (const event of response.generateAssistantResponseResponse) {
    if ('contentBlockDeltaEvent' in event) {
        // 处理增量内容
        const delta = event.contentBlockDeltaEvent?.delta
        console.log(delta?.text)
    }
    if ('contentBlockDoneEvent' in event) {
        // 内容块完成
        break
    }
}
```

## 九、逆向工程要点

### 1. 如何获取 Token

1. **从 SSO 缓存读取**:
   ```bash
   # macOS/Linux
   cat ~/.aws/sso/cache/*.json | jq '.accessToken'
   ```

2. **从 VS Code 状态读取**:
   - 位置: `~/Library/Application Support/Code/User/globalStorage/amazonwebservices.amazon-q-vscode/`
   - 需要解析 Memento 存储 

3. **从连接对象获取**:
   ```typescript
   const token = await AuthUtil.instance.getBearerToken()
   ```

### 2. 如何构造请求

1. **确定认证方式**: 检查连接类型
2. **获取凭证**: Bearer Token 或 IAM Credentials
3. **创建客户端**: 使用对应的客户端类
4. **构造请求**: 按照类型定义构造请求对象
5. **发送请求**: 调用对应的方法

### 3. 如何解析响应

1. **检查元数据**: `response.$metadata`
2. **处理流式响应**: 迭代响应流
3. **提取内容**: 从 `contentBlockDeltaEvent` 提取增量内容
4. **处理完成事件**: `contentBlockDoneEvent` 表示完成

## 十、安全注意事项

1. **Token 加密**: Token 在传输到 Language Server 时会被加密
2. **Token 刷新**: Token 会自动刷新，避免过期
3. **凭证存储**: 敏感信息存储在系统安全存储中（钥匙串/Credential Manager）
4. **HTTPS**: 所有 API 调用都通过 HTTPS 进行

## 十一、调试和监控

### 1. 查看日志

```typescript
// 启用调试日志
getLogger().debug('Request: %O', request)
getLogger().debug('Response: %O', response)
```

### 2. 网络拦截

可以使用代理工具（如 Charles、Fiddler）拦截 HTTPS 请求，但需要：
1. 配置代理
2. 安装证书
3. 解密 HTTPS 流量

### 3. 代码注入

在开发环境中，可以通过修改客户端代码来：
1. 打印请求/响应
2. 修改请求参数
3. 模拟响应

## 十二、相关文件清单

### 核心文件
- `packages/core/src/codewhispererChat/clients/chat/v0/chat.ts` - ChatSession 实现
- `packages/core/src/shared/clients/codewhispererChatClient.ts` - SSO 客户端创建
- `packages/core/src/shared/clients/qDeveloperChatClient.ts` - IAM 客户端创建
- `packages/core/src/codewhisperer/util/authUtil.ts` - Token 获取
- `packages/amazonq/src/lsp/auth.ts` - LSP 认证管理

### 生成的客户端代码
- `src.gen/@amzn/codewhisperer-streaming/` - SSO 流式客户端
- `src.gen/@amzn/amazon-q-developer-streaming-client/` - IAM 流式客户端

### 配置文件
- `packages/core/src/codewhisperer/region/regionProfileManager.ts` - 区域和端点配置
- `packages/core/src/codewhisperer/client/codewhisperer.ts` - 客户端配置

