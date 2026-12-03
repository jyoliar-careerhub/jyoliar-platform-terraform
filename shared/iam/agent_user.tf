# 로컬 하네스 agent 전용 IAM user — 계정 구성 · 비용을 읽기만 한다.
#
# 자격증명은 사람이 이 user 로 `aws login` 해서 받는 단기 자격증명이다. 캐시(~/.aws/login/cache)는
# agent 가 읽을 수 있으므로, 읽기 전용은 이 user 의 권한 자체로 보장한다.
# 선을 긋는 기준은 Kubernetes 의 agent 권한과 같다 — 리소스의 존재와 구성은 보되,
# 비밀 값과 저장 데이터의 내용은 보지 못한다.
#
# 만들지 않는 것:
# - access key — 로컬에 장수명 키를 두지 않는다.
# - 콘솔 비밀번호(login profile) · MFA 기기 — Terraform 으로 만들면 비밀번호가 state 에 남는다.
#   사람이 콘솔에서 설정한다.
resource "aws_iam_user" "agent" {
  name = "agent-readonly"
}

data "aws_caller_identity" "current" {}

resource "aws_iam_user_policy" "agent" {
  name = "agent-readonly"
  user = aws_iam_user.agent.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      # 비밀 값 · 저장 데이터 — 관리형 정책의 현재 내용에 기대지 않고 명시적으로 거부한다.
      # SSM 은 SecureString 복호화만 거부한다(kms:Decrypt). String 값 조회는 거부 대상이 아니다.
      {
        Sid    = "DenySecretValues"
        Effect = "Deny"
        Action = [
          "kms:Decrypt",
          "secretsmanager:GetSecretValue",
          "secretsmanager:BatchGetSecretValue",
          "s3:GetObject*",
        ]
        Resource = "*"
      },
      # ViewOnlyAccess 에 섞인 조회가 아닌 action — 읽기 전용 user 에게 필요 없다.
      # (ViewOnlyAccess v49 를 Get · List · Describe 꼴 밖으로 훑어 찾은 것)
      {
        Sid    = "DenyBearerTokenCalls"
        Effect = "Deny"
        Action = [
          "bedrock-mantle:CallWithBearerToken",
          "aws-external-anthropic:CallWithBearerToken",
        ]
        Resource = "*"
      },
      # 비용 · 사용량 · 예산 조회 — ViewOnlyAccess 에는 없다.
      # 결제 수단 · 청구서 문서 · 세금 정보(billing · invoicing · payments · tax · aws-portal ·
      # cur:GetClassicReport)는 주지 않는다 — 그래서 AWSBillingReadOnlyAccess 를 쓰지 않는다.
      {
        Sid    = "AllowCostAndUsageRead"
        Effect = "Allow"
        Action = [
          "ce:Get*",
          "ce:Describe*",
          "ce:List*",
          "budgets:ViewBudget",
          "budgets:Describe*",
          "freetier:Get*",
          "cur:DescribeReportDefinitions",
          "cur:GetUsageReport",
        ]
        Resource = "*"
      },
      # `aws login` — 같은 기기 로그인(localhost)만 허용한다. 원격 기기 로그인(remote)은 열지 않는다.
      {
        Sid    = "AllowLocalSignIn"
        Effect = "Allow"
        Action = [
          "signin:AuthorizeOAuth2Access",
          "signin:CreateOAuth2Token",
        ]
        Resource = "arn:aws:signin:*:${data.aws_caller_identity.current.account_id}:oauth2/public-client/localhost"
      },
    ]
  })
}

# 이 user 에 붙는 권한은 ViewOnlyAccess 와 위 인라인 정책이 전부다 — 밖에서 붙인 정책은
# plan 에 drift 로 드러나고 apply 때 떼어진다. 그룹 소속은 선언하지 않는다.
#
# 관리형 정책은 이 리소스가 직접 붙인다(목록에 있고 붙어 있지 않으면 attach) — 개별
# aws_iam_user_policy_attachment 를 두지 않는다.
#
# 리소스 조회 — ViewOnlyAccess 는 목록과 기본 메타데이터에 머문다.
# (ReadOnlyAccess 는 S3 객체 · DynamoDB 항목 같은 저장 데이터까지 읽으므로 쓰지 않는다.)
#
# destroy 는 정책을 떼지 않는다 — user 를 지울 때는 policy_arns = [] 로 먼저 apply 한다.
resource "aws_iam_user_policy_attachments_exclusive" "agent" {
  user_name   = aws_iam_user.agent.name
  policy_arns = ["arn:aws:iam::aws:policy/job-function/ViewOnlyAccess"]
}

resource "aws_iam_user_policies_exclusive" "agent" {
  user_name    = aws_iam_user.agent.name
  policy_names = [aws_iam_user_policy.agent.name]
}
