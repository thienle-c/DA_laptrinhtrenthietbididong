<?php
declare(strict_types=1);

/**
 * Ngoại lệ nghiệp vụ có kiểm soát cho các API GPS, không làm rò rỉ SQL hay stack trace.
 */
final class LocationApiException extends RuntimeException
{
    public function __construct(
        private readonly int $httpStatus,
        private readonly string $errorCode,
        string $message
    ) {
        parent::__construct($message);
    }

    public function getHttpStatus(): int
    {
        return $this->httpStatus;
    }

    public function getErrorCode(): string
    {
        return $this->errorCode;
    }
}
