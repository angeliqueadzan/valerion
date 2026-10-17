package main

import (
	"context"
	"fmt"
	"os"

	"github.com/angelique/valerion-backend/internal/service"
	"github.com/joho/godotenv"
)

func main() {
	godotenv.Load()
	key := os.Getenv("OPENROUTER_API_KEY")
	svc := service.NewOpenRouterLLMService(key, "", "")
	result, err := svc.ClassifyIntent(context.Background(), "tolong saya jatuh di kamar mandi", nil)
	if err != nil {
		fmt.Println("ERROR:", err)
		os.Exit(1)
	}
	fmt.Printf("Intent: %s\n", result.Intent)
}
