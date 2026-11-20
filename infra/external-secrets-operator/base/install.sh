kubectl create -f namespace.yaml

CRED_FILE=$HOME/.aws/credentials
AWS_ID=$(awk -F '[ =]+' '/^\[default\]/{f=1;next} /^\[/{f=0} f && /aws_access_key_id/{print $2}' "$CRED_FILE")
AWS_KEY=$(awk -F '[ =]+' '/^\[default\]/{f=1;next} /^\[/{f=0} f && /aws_secret_access_key/{print $2}' "$CRED_FILE")
    
kubectl create secret generic aws-ssm-credentials -n external-secrets \
  --from-literal=aws_access_key_id="$AWS_ID" \
  --from-literal=aws_secret_access_key="$AWS_KEY"

kubectl apply -n argocd -f ../release-configs/test.yaml 