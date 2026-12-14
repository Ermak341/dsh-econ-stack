# @local/dsh-costmaxx-mcp — CostMax как stdio MCP-сервер.
#
# Скрипт установки подставляет абсолютные пути к бинарнику costmaxx и к его
# каталогу. На Windows он же добавляет блок env с PATH до sh из Git for Windows,
# на Unix строка-маркер просто удаляется.
#
# costmaxx говорит newline-delimited JSON — ровно тот формат, который использует
# stdio-транспорт официального TypeScript MCP SDK, поэтому --spec-framing не нужен.
#
# costmax_run исполняет команду как `sh -c "<command>"`; на Windows без sh в PATH
# инструмент падает с "exec: \"sh\": executable file not found".

- insert:
    - id: costmaxx-mcp
      name: '@deepseek-ai/dsh-mcp-client'
      config:
        serverName: costmaxx
        transport: stdio
        command: '@@COSTMAXX_EXE@@'
        args:
          - mcp
@@ENV_BLOCK@@
        cwd: '@@COSTMAXX_DIR@@'
        toolCallTimeoutMs: 120000
        failOnStartupError: true
