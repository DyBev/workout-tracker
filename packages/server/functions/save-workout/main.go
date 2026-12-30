package main

import (
	"context"
	"log"
	"os"

	"dybev.uk/workout-tracker/packages/server/functions/save-workout/handler"
	"github.com/aws/aws-lambda-go/lambda"
	"github.com/aws/aws-sdk-go-v2/config"
	"github.com/aws/aws-sdk-go-v2/feature/dynamodb/attributevalue"
	"github.com/aws/aws-sdk-go-v2/service/dynamodb"
)

func main() {
	tableName := os.Getenv("TABLE_NAME")
	cfg, err := config.LoadDefaultConfig(context.Background(), config.WithRegion("eu-west-2"))
	if err != nil {
		log.Fatalf("unable to load AWS config: %v", err)
	}

	client := dynamodb.NewFromConfig(cfg)
	attrubuteMarshalMapper := attributevalue.MarshalMap
	h := handler.NewHandler(client, attrubuteMarshalMapper, tableName)

	lambda.Start(h.HandleRequest)
}
