# Siwapp-on-AWS Documentation

| Guide | Markdown | HTML |
|-------|----------|------|
| **Database troubleshooting** | [DB-Troubleshooting-Guide.md](./DB-Troubleshooting-Guide.md) | [DB-Troubleshooting-Guide.html](./DB-Troubleshooting-Guide.html) |
| **VPC flow logs (CSW connector)** | [FLOW-LOGS-TROUBLESHOOTING.md](./FLOW-LOGS-TROUBLESHOOTING.md) | — |
| **NemesIIS / IIS KEV — CSW runbook + Cursor prompts** | [CSW-IIS-NemesIIS-Runbook.md](./CSW-IIS-NemesIIS-Runbook.md) | — |

## Regenerate HTML

```bash
cd docs && ./build.sh
```

Commit both `.md` and `.html` so customers can read the guide directly on GitHub without building locally.
