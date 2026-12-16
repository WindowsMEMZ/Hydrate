//
//  Networking.swift
//  Hydrate
//
//  Created by memz233 on 12/17/26.
//

import Foundation

enum Networking {
    static func requestWorks(
        _ url: String,
        method: Method = .get,
        parameters: [String: (any Sendable)?]? = nil,
        headers: [String: String] = [:]
    ) async throws -> WorkPage {
        let data = try await requestData(url, method: method, parameters: parameters, headers: headers)
        return try JSONDecoder().decode(WorkPage.self, from: data)
    }
    
    static func requestWorks(
        _ url: String,
        method: Method = .get,
        parameters: [String: (any Sendable)?]? = nil,
        headers: [String: String] = [:],
        callback: @escaping @MainActor (WorkPage?) -> Void
    ) {
        Task { @MainActor in
            let page = try? await requestWorks(url, method: method, parameters: parameters, headers: headers)
            callback(page)
        }
    }
    
    static func authenticate(
        _ url: String,
        parameters: [String: (any Sendable)?],
        callback: @escaping @MainActor (AccountResponse?) -> Void
    ) {
        Task { @MainActor in
            do {
                let data = try await requestData(url, method: .post, parameters: parameters)
                callback(try JSONDecoder().decode(AccountResponse.self, from: data))
            } catch NetworkError.http(_, let data) {
                let response = try? JSONDecoder().decode(AccountResponse.self, from: data)
                callback(AccountResponse(error: response?.error))
            } catch {
                callback(nil)
            }
        }
    }
    
    static func setFavorite(
        _ favorite: Bool,
        for workID: Int,
        completion: @escaping @MainActor (Bool) -> Void = { _ in }
    ) {
        let url = "https://api.asmr.one/api/review"
        requestData(
            favorite ? url : "\(url)?work_id=\(workID)",
            method: favorite ? .put : .delete,
            parameters: favorite ? ["work_id": workID, "rating": 5, "review_text": nil, "progress": nil] : nil,
            headers: globalRequestHeaders
        ) { _, success in
            completion(success)
        }
    }
    
    static func requestData(
        _ address: String,
        method: Method = .get,
        parameters: [String: (any Sendable)?]? = nil,
        headers: [String: String] = [:]
    ) async throws -> Data {
        guard let url = URL(string: address) else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.httpMethod = method.rawValue
        request.allHTTPHeaderFields = headers
        if let parameters {
            let body = parameters.mapValues { $0 ?? NSNull() }
            guard JSONSerialization.isValidJSONObject(body) else { throw NetworkError.invalidParameters }
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200..<300).contains(response.statusCode) else {
            throw NetworkError.http(response.statusCode, data)
        }
        return data
    }
    
    static func requestData(
        _ address: String,
        method: Method = .get,
        parameters: [String: (any Sendable)?]? = nil,
        headers: [String: String] = [:],
        callback: @escaping @MainActor (Data, Bool) -> Void
    ) {
        Task { @MainActor in
            if let data = try? await requestData(
                address,
                method: method,
                parameters: parameters,
                headers: headers
            ) {
                callback(data, true)
            } else {
                callback(Data(), false)
            }
        }
    }
    
    static func streamRequest(
        _ url: URL,
        headers: [String: String] = [:]
    ) -> AsyncThrowingStream<Data, Error> {
        var request = URLRequest(url: url)
        request.allHTTPHeaderFields = headers
        
        return AsyncThrowingStream { continuation in
            let task = URLSession.shared.dataTask(with: request)
            task.delegate = StreamDelegate(continuation: continuation)
            continuation.onTermination = { [weak task] _ in
                task?.cancel()
            }
            task.resume()
        }
    }
    
    struct AccountResponse: Decodable {
        var token: String?
        var user: User?
        var error: String?
        
        struct User: Decodable {
            let name: String
        }
    }
    
    enum Method: String {
        case get = "GET"
        case post = "POST"
        case put = "PUT"
        case delete = "DELETE"
    }
    
    private final class StreamDelegate: NSObject, URLSessionDataDelegate {
        let continuation: AsyncThrowingStream<Data, Error>.Continuation
        
        init(continuation: AsyncThrowingStream<Data, Error>.Continuation) {
            self.continuation = continuation
        }
        
        func urlSession(
            _ session: URLSession,
            dataTask: URLSessionDataTask,
            didReceive response: URLResponse
        ) async -> URLSession.ResponseDisposition {
            if let response = response as? HTTPURLResponse,
               !(200..<300).contains(response.statusCode) {
                continuation.finish(throwing: NetworkError.http(response.statusCode, Data()))
                return .cancel
            }
            return .allow
        }
        
        func urlSession(
            _ session: URLSession,
            dataTask: URLSessionDataTask,
            didReceive data: Data
        ) {
            continuation.yield(data)
        }
        
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            didCompleteWithError error: Error?
        ) {
            continuation.finish(throwing: error)
        }
    }
    
    private enum NetworkError: Error {
        case invalidParameters
        case http(Int, Data)
    }
}
