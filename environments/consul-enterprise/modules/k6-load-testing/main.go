package main

import (
	"context"
	"fmt"
	"log"
	"math"
	"net/http"
	"os"
	"strconv"
	"strings"
	"sync"
	"time"

	api "github.com/hashicorp/consul/api"
)

// Configuration for the stress test
type StressTestConfig struct {
	ConsulAddress    string
	ConsulToken      string
	PartitionCount   int
	NamespaceCount   int // Per partition
	ServiceCount     int // Per namespace
	GoroutineCount   int
	MaxRetries       int
	BaseBackoffMs    int
}

// Retry configuration
type RetryConfig struct {
	MaxRetries    int
	BaseBackoffMs int
}

// Load configuration from environment variables with defaults
func loadConfig() StressTestConfig {
	config := StressTestConfig{
		ConsulAddress:  getEnvOrDefault("CONSUL_ADDRESS", "http://consul.consul.projectrefuge.io:8500"),
		ConsulToken:    getEnvOrDefault("CONSUL_TOKEN", "09bcb4df-6545-d78c-33f5-69ff3c374a81"),
		PartitionCount: getEnvIntOrDefault("PARTITION_COUNT", 1),
		NamespaceCount: getEnvIntOrDefault("NAMESPACE_COUNT", 90000),
		ServiceCount:   getEnvIntOrDefault("SERVICE_COUNT", 10),
		GoroutineCount: getEnvIntOrDefault("GOROUTINE_COUNT", 2),
		MaxRetries:     getEnvIntOrDefault("MAX_RETRIES", 6),
		BaseBackoffMs:  getEnvIntOrDefault("BASE_BACKOFF_MS", 1000),
	}
	return config
}

func getEnvOrDefault(key, defaultValue string) string {
	if value := os.Getenv(key); value != "" {
		return value
	}
	return defaultValue
}

func getEnvIntOrDefault(key string, defaultValue int) int {
	if value := os.Getenv(key); value != "" {
		if intValue, err := strconv.Atoi(value); err == nil {
			return intValue
		}
	}
	return defaultValue
}

// Retry function with exponential backoff
func retryWithBackoff(operation func() error, config RetryConfig, operationName string) error {
	var lastErr error
	
	for attempt := 1; attempt <= config.MaxRetries; attempt++ {
		err := operation()
		if err == nil {
			if attempt > 1 {
				log.Printf("SUCCESS: %s succeeded on attempt %d", operationName, attempt)
			}
			return nil
		}
		
		lastErr = err
		
		if attempt == config.MaxRetries {
			log.Printf("FAILED: %s failed after %d attempts: %v", operationName, config.MaxRetries, err)
			return fmt.Errorf("%s failed after %d attempts: %v", operationName, config.MaxRetries, err)
		}
		
		// Check if error suggests we should retry
		if !isRetryableError(err) {
			log.Printf("NON-RETRYABLE: %s failed with non-retryable error: %v", operationName, err)
			return err
		}
		
		// Calculate exponential backoff: baseMs * 2^(attempt-1) + jitter
		backoffMs := float64(config.BaseBackoffMs) * math.Pow(2, float64(attempt-1))
		jitterMs := float64(config.BaseBackoffMs) * 0.1 * float64(attempt) // Add some jitter
		totalBackoffMs := backoffMs + jitterMs
		
		// Cap at 30 seconds
		if totalBackoffMs > 30000 {
			totalBackoffMs = 30000
		}
		
		backoffDuration := time.Duration(totalBackoffMs) * time.Millisecond
		
		log.Printf("RETRY: %s attempt %d failed: %v. Retrying in %v...", 
			operationName, attempt, err, backoffDuration)
		
		time.Sleep(backoffDuration)
	}
	
	return lastErr
}

// Determine if an error is retryable
func isRetryableError(err error) bool {
	if err == nil {
		return false
	}
	
	errStr := strings.ToLower(err.Error())
	
	// Network-related errors that should be retried
	retryableErrors := []string{
		"connection reset by peer",
		"connection refused",
		"timeout",
		"temporary failure",
		"network is unreachable",
		"no route to host",
		"broken pipe",
		"context deadline exceeded",
		"i/o timeout",
		"dial tcp",
		"connection timed out",
		"server closed connection",
		"unexpected eof",
	}
	
	for _, retryable := range retryableErrors {
		if strings.Contains(errStr, retryable) {
			return true
		}
	}
	
	// HTTP 5xx errors should be retried
	if strings.Contains(errStr, "500") || strings.Contains(errStr, "502") || 
	   strings.Contains(errStr, "503") || strings.Contains(errStr, "504") {
		return true
	}
	
	// Rate limiting should be retried
	if strings.Contains(errStr, "429") || strings.Contains(errStr, "rate limit") {
		return true
	}
	
	return false
}

func NewConsulClient(address, token string) (*api.Client, error) {
	config := api.DefaultConfig()
	config.Address = address
	config.Token = token
	
	// Initialize HttpClient if it's nil and set timeout
	if config.HttpClient == nil {
		config.HttpClient = &http.Client{}
	}
	config.HttpClient.Timeout = 30 * time.Second
	
	return api.NewClient(config)
}

func createPartition(client *api.Client, partitionName string, retryConfig RetryConfig) error {
	operation := func() error {
		partition := &api.Partition{
			Name:          partitionName,
			Description:   fmt.Sprintf("Stress test partition: %s", partitionName),
			DisableGossip: false, // Enable gossip for production-like testing
		}
		
		_, _, err := client.Partitions().Create(context.Background(), partition, &api.WriteOptions{})
		if err != nil {
			return fmt.Errorf("failed to create partition %s: %v", partitionName, err)
		}
		return nil
	}
	
	err := retryWithBackoff(operation, retryConfig, fmt.Sprintf("createPartition(%s)", partitionName))
	if err == nil {
		log.Printf("Successfully created partition: %s", partitionName)
	}
	return err
}

func createPartitions(client *api.Client, config StressTestConfig) error {
	log.Printf("Creating %d admin partitions with %d goroutines...", config.PartitionCount, config.GoroutineCount)
	
	retryConfig := RetryConfig{
		MaxRetries:    config.MaxRetries,
		BaseBackoffMs: config.BaseBackoffMs,
	}
	
	var wg sync.WaitGroup
	partitionChan := make(chan string, config.PartitionCount)
	errorChan := make(chan error, config.PartitionCount)

	// Generate partition names
	go func() {
		defer close(partitionChan)
		for i := 1; i <= config.PartitionCount; i++ {
			partitionChan <- fmt.Sprintf("stress-partition-%d", i)
		}
	}()

	// Create partitions concurrently
	for i := 0; i < min(config.GoroutineCount, config.PartitionCount); i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for partitionName := range partitionChan {
				if err := createPartition(client, partitionName, retryConfig); err != nil {
					errorChan <- err
				}
			}
		}()
	}

	wg.Wait()
	close(errorChan)

	// Check for errors
	var errors []error
	for err := range errorChan {
		errors = append(errors, err)
	}

	if len(errors) > 0 {
		return fmt.Errorf("partition creation failed with %d errors, first error: %v", len(errors), errors[0])
	}

	log.Printf("Successfully created all %d partitions", config.PartitionCount)
	return nil
}

func createNamespace(client *api.Client, partitionName, namespaceName string, retryConfig RetryConfig) error {
	operation := func() error {
		namespace := &api.Namespace{
			Name:        namespaceName,
			Description: fmt.Sprintf("Stress test namespace in partition %s", partitionName),
		}
		
		_, _, err := client.Namespaces().Create(namespace, &api.WriteOptions{
			Partition: partitionName,
		})
		if err != nil {
			return fmt.Errorf("failed to create namespace %s in partition %s: %v", namespaceName, partitionName, err)
		}
		return nil
	}
	
	err := retryWithBackoff(operation, retryConfig, fmt.Sprintf("createNamespace(%s/%s)", partitionName, namespaceName))
	if err == nil {
		log.Printf("Successfully created namespace: %s in partition: %s", namespaceName, partitionName)
	}
	return err
}

func createNamespacesForPartition(client *api.Client, partitionName string, config StressTestConfig) error {
	log.Printf("Creating %d namespaces in partition %s...", config.NamespaceCount, partitionName)
	
	retryConfig := RetryConfig{
		MaxRetries:    config.MaxRetries,
		BaseBackoffMs: config.BaseBackoffMs,
	}
	
	var wg sync.WaitGroup
	namespaceChan := make(chan string, config.NamespaceCount)
	errorChan := make(chan error, config.NamespaceCount)

	// Generate namespace names
	go func() {
		defer close(namespaceChan)
		for i := 1; i <= config.NamespaceCount; i++ {
			namespaceChan <- fmt.Sprintf("stress-ns-%d", i)
		}
	}()

	// Create namespaces concurrently
	for i := 0; i < min(config.GoroutineCount, config.NamespaceCount); i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for namespaceName := range namespaceChan {
				if err := createNamespace(client, partitionName, namespaceName, retryConfig); err != nil {
					errorChan <- err
				}
			}
		}()
	}

	wg.Wait()
	close(errorChan)

	// Check for errors
	var errors []error
	for err := range errorChan {
		errors = append(errors, err)
	}

	if len(errors) > 0 {
		return fmt.Errorf("namespace creation failed with %d errors in partition %s, first error: %v", len(errors), partitionName, errors[0])
	}

	log.Printf("Successfully created all %d namespaces in partition %s", config.NamespaceCount, partitionName)
	return nil
}

func registerService(client *api.Client, partitionName, namespaceName, serviceName string, serviceID int, retryConfig RetryConfig) error {
	operation := func() error {
		// Use Catalog API for external service registration and bulk operations
		nodeID := fmt.Sprintf("stress-node-%s-%s-%d", partitionName, namespaceName, serviceID)
		serviceFullID := fmt.Sprintf("%s-service-%d", namespaceName, serviceID)
		
		service := &api.CatalogRegistration{
			Node:    nodeID,
			Address: "127.0.0.1",
			NodeMeta: map[string]string{
				"external-node": "true",      // Standard ESM detection key
				"external-probe": "true",     // Enable ESM node health probing
				"stress-test": "true",
				"partition":  partitionName,
				"namespace":  namespaceName,
			},
			Service: &api.AgentService{
				ID:      serviceFullID,
				Service: serviceName,
				Address: "127.0.0.1",
				Port:    8080, // Use consistent port for all test services
				Tags:    []string{"stress-test", "environment:dev", fmt.Sprintf("partition:%s", partitionName)},
				Meta: map[string]string{
					"partition":  partitionName,
					"namespace":  namespaceName,
					"test-type":  "stress",
					"created-at": time.Now().Format(time.RFC3339),
					"node-id":    nodeID,
				},
			},
			Check: &api.AgentCheck{
				Node:      nodeID,
				CheckID:   fmt.Sprintf("service:%s", serviceFullID),
				Name:      fmt.Sprintf("%s health check", serviceName),
				Status:    "passing", // Start with passing status for stress testing
				ServiceID: serviceFullID,
				Definition: api.HealthCheckDefinition{
					HTTP: "http://127.0.0.1:8080/health", // Fixed endpoint for all services
					IntervalDuration: 30 * time.Second,
					TimeoutDuration:  5 * time.Second,
					DeregisterCriticalServiceAfterDuration: 60 * time.Second,
				},
			},
		}

		_, err := client.Catalog().Register(service, &api.WriteOptions{
			Partition: partitionName,
			Namespace: namespaceName,
		})
		if err != nil {
			return fmt.Errorf("failed to register service %s via Catalog API: %v", serviceName, err)
		}
		return nil
	}
	
	err := retryWithBackoff(operation, retryConfig, 
		fmt.Sprintf("registerService(%s/%s/%s)", partitionName, namespaceName, serviceName))
	if err == nil {
		log.Printf("Registered service via Catalog: %s in %s/%s", serviceName, partitionName, namespaceName)
	}
	return err
}

func registerServicesForNamespace(client *api.Client, partitionName, namespaceName string, config StressTestConfig) error {
	retryConfig := RetryConfig{
		MaxRetries:    config.MaxRetries,
		BaseBackoffMs: config.BaseBackoffMs,
	}
	
	for serviceID := 1; serviceID <= config.ServiceCount; serviceID++ {
		serviceName := fmt.Sprintf("stress-service-%d", serviceID)
		
		if err := registerService(client, partitionName, namespaceName, serviceName, serviceID, retryConfig); err != nil {
			return err
		}
	}
	
	log.Printf("Registered all %d services in %s/%s", config.ServiceCount, partitionName, namespaceName)
	return nil
}

func min(a, b int) int {
	if a < b {
		return a
	}
	return b
}

func main() {
	// Load configuration from environment variables with defaults
	config := loadConfig()

	log.Printf("Starting Consul Enterprise Stress Test with Retry Logic")
	log.Printf("Configuration:")
	log.Printf("  Consul Address: %s", config.ConsulAddress)
	log.Printf("  Admin Partitions: %d", config.PartitionCount)
	log.Printf("  Namespaces per Partition: %d", config.NamespaceCount)
	log.Printf("  Services per Namespace: %d", config.ServiceCount)
	log.Printf("  Concurrent Goroutines: %d", config.GoroutineCount)
	log.Printf("  Max Retries per Operation: %d", config.MaxRetries)
	log.Printf("  Base Backoff: %dms", config.BaseBackoffMs)
	log.Printf("Target: %d partitions × %d namespaces × %d services = %d total resources", 
		config.PartitionCount, config.NamespaceCount, config.ServiceCount,
		config.PartitionCount * config.NamespaceCount * config.ServiceCount)

	client, err := NewConsulClient(config.ConsulAddress, config.ConsulToken)
	if err != nil {
		log.Fatalf("Error creating Consul client: %v", err)
	}

	startTime := time.Now()

	// Phase 1: Create admin partitions
	log.Printf("\n=== PHASE 1: Creating Admin Partitions ===")
	if err := createPartitions(client, config); err != nil {
		log.Fatalf("Partition creation failed: %v", err)
	}

	// Phase 2: Create namespaces in each partition
	log.Printf("\n=== PHASE 2: Creating Namespaces ===")
	for i := 1; i <= config.PartitionCount; i++ {
		partitionName := fmt.Sprintf("stress-partition-%d", i)
		if err := createNamespacesForPartition(client, partitionName, config); err != nil {
			log.Fatalf("Namespace creation failed for partition %s: %v", partitionName, err)
		}
	}

	// Phase 3: Register services in each namespace
	log.Printf("\n=== PHASE 3: Registering Services ===")
	var wg sync.WaitGroup
	
	for i := 1; i <= config.PartitionCount; i++ {
		partitionName := fmt.Sprintf("stress-partition-%d", i)
		
		for j := 1; j <= config.NamespaceCount; j++ {
			namespaceName := fmt.Sprintf("stress-ns-%d", j)
			
			wg.Add(1)
			go func(pName, nName string) {
				defer wg.Done()
				if err := registerServicesForNamespace(client, pName, nName, config); err != nil {
					log.Printf("Service registration failed for %s/%s: %v", pName, nName, err)
				}
			}(partitionName, namespaceName)
		}
	}

	wg.Wait()

	duration := time.Since(startTime)
	totalResources := config.PartitionCount * config.NamespaceCount * config.ServiceCount
	
	log.Printf("\n=== STRESS TEST COMPLETE ===")
	log.Printf("Total Duration: %v", duration)
	log.Printf("Total Resources Created: %d", totalResources)
	log.Printf("Resources/Second: %.2f", float64(totalResources)/duration.Seconds())
}
